"""Small secrets at rest, protected with Windows DPAPI.

`protect(data)` / `unprotect(blob)` wrap CryptProtectData / CryptUnprotectData for the current
Windows user (no prompt, an Orbit-specific entropy), so a copied file is useless on another account
or PC. On other systems (tests, the pretend PC on a Mac) there is no DPAPI: `available()` is False
and `read_json_secret` / `write_json_secret` keep the plain JSON in a 0600 file, as before.

The Sunshine web UI login (`.orbit-sunshine-login`) uses this:
- on Windows the file holds `{"format": "dpapi-v1", "data": "<base64 DPAPI blob>"}`;
- elsewhere it holds `{"format": "plain-v1", ...values}`;
- a file from an older agent (plain `{"username", "password"}`) is still read and, on Windows,
  rewritten protected the first time it is read (`migrated` in the result).
"""
import base64
import binascii
import ctypes
import json
import os
from pathlib import Path

DPAPI_FORMAT = "dpapi-v1"
PLAIN_FORMAT = "plain-v1"
ENTROPY = b"Orbit PC Companion secret v1"
CRYPTPROTECT_UI_FORBIDDEN = 0x1


class _Blob(ctypes.Structure):
    _fields_ = [("cbData", ctypes.c_uint32), ("pbData", ctypes.POINTER(ctypes.c_char))]


def available():
    return os.name == "nt"


def _blob(data):
    buffer = ctypes.create_string_buffer(bytes(data), len(data))
    return _Blob(len(data), ctypes.cast(buffer, ctypes.POINTER(ctypes.c_char))), buffer


def _call(function_name, data):
    crypt32 = ctypes.WinDLL("crypt32", use_last_error=True)
    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    source, source_buffer = _blob(data)
    entropy, entropy_buffer = _blob(ENTROPY)
    output = _Blob()
    function = getattr(crypt32, function_name)
    function.argtypes = [ctypes.POINTER(_Blob), ctypes.c_void_p, ctypes.POINTER(_Blob), ctypes.c_void_p,
                         ctypes.c_void_p, ctypes.c_uint32, ctypes.POINTER(_Blob)]
    function.restype = ctypes.c_int
    ok = function(ctypes.byref(source), None, ctypes.byref(entropy), None, None,
                  CRYPTPROTECT_UI_FORBIDDEN, ctypes.byref(output))
    del source_buffer, entropy_buffer
    if not ok:
        raise OSError(ctypes.get_last_error(), f"{function_name} failed")
    try:
        return ctypes.string_at(output.pbData, output.cbData)
    finally:
        kernel32.LocalFree.argtypes = [ctypes.c_void_p]
        kernel32.LocalFree(ctypes.cast(output.pbData, ctypes.c_void_p))


def protect(data):
    """DPAPI blob of `data` for the current Windows user. OSError elsewhere or on failure."""
    if not available():
        raise OSError("DPAPI is only available on Windows")
    return _call("CryptProtectData", data)


def unprotect(blob):
    if not available():
        raise OSError("DPAPI is only available on Windows")
    return _call("CryptUnprotectData", blob)


def _write_private(path, text):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
        stream.write(text)
    os.replace(temporary, path)
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass


def write_json_secret(path, values, protector=None):
    """Saves a small dict: DPAPI-protected on Windows, private plain JSON elsewhere.

    `protector` (tests) replaces DPAPI's `protect`."""
    encoded = json.dumps(values, separators=(",", ":")).encode("utf-8")
    protect_function = protector or (protect if available() else None)
    if protect_function is not None:
        document = {"format": DPAPI_FORMAT, "data": base64.b64encode(protect_function(encoded)).decode("ascii")}
    else:
        document = {"format": PLAIN_FORMAT, **values}
    _write_private(path, json.dumps(document))


def read_json_secret(path, protector=None, unprotector=None):
    """(values dict or None, migrated). A legacy plain file is rewritten protected when DPAPI (or the
    test `protector`) is available. Unreadable or undecryptable files read as None."""
    try:
        document = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None, False
    if not isinstance(document, dict):
        return None, False
    if document.get("format") == DPAPI_FORMAT:
        unprotect_function = unprotector or (unprotect if available() else None)
        if unprotect_function is None:
            return None, False
        data = document.get("data")
        if not isinstance(data, str):
            return None, False
        try:
            values = json.loads(unprotect_function(base64.b64decode(data, validate=True)))
        except (OSError, ValueError, TypeError, binascii.Error, UnicodeDecodeError):
            return None, False
        return (values if isinstance(values, dict) else None), False
    values = {key: value for key, value in document.items() if key != "format"}
    protect_function = protector or (protect if available() else None)
    if protect_function is None:
        return values, False
    try:
        write_json_secret(path, values, protector=protect_function)
    except OSError:
        return values, False
    return values, True
