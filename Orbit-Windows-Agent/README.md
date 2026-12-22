# Orbit Agent pentru Windows

Agentul **4.8.0b2** citește componentele PC-ului și oferă asociere automată prin cod, monitorizare, control, fișiere și transfer, clipboard text, mixer audio și istoric de sesiuni. Nu presupune un anumit procesor, GPU, cooler sau capacitate de memorie. Aplicația are taburile **Overview / Library / Files / Remote / Tools**; setările sunt în **Tools → Settings**.

## Pornire, instalare și conectare

1. Instalează **Python 3.11 sau mai nou** de la [python.org](https://www.python.org/downloads/windows/), cu opțiunea **Add Python to PATH**.
2. **Instalare rapidă (recomandat):** deschide `install_orbit.bat`. Acesta creează mediul Python, instalează dependențele, compilează automat executabilul nativ `OrbitCompanion.exe` (fără fereastră de consolă, cu pictograma `orbit.ico`), creează scurtături pe **Desktop** și în **Start Menu** și pornește companionul în System Tray.
   - Alternativ, poți rula direct `start_agent.bat` sau poți construi un executabil complet independent (`dist\OrbitCompanion.exe`, fără să necesite Python pe alte PC-uri) rulând `build_exe.bat`.
3. Apasă click sau click-dreapta pe pictograma Orbit din **System Tray** (dreapta-jos / **Hidden icons**) pentru meniul rapid:
   - **Run at Windows startup**: activează sau dezactivează pornirea automată în fundal la autentificarea în Windows (`HKCU\Software\Microsoft\Windows\CurrentVersion\Run`).
   - **Check for updates...**: verifică pe GitHub (`https://github.com/AceDimi2005/Orbit`) dacă a apărut o versiune publică nouă a companionului de PC și permite descărcarea și instalarea automată a actualizării (sau deschiderea paginii de release).
   - **Connection details...**: afișează IP-ul, portul HTTPS și amprenta SHA-256 a certificatului.
   - **Copy manual pairing token...**: după confirmare, creează un token nou pentru **un singur dispozitiv** și îl copiază în clipboard (apare în **Paired devices** ca „Manual setup”). Tokenul nu mai este scris în consolă sau în `agent.log`.
   - **Paired devices**: lista dispozitivelor asociate (nume, ultima conectare). Click pe unul → **Revoke** îi oprește imediat accesul, fără să le afecteze pe celelalte. **Shared token (older Orbit apps)** revocă tokenul comun din `.orbit-token`, folosit de dispozitivele asociate înainte de 4.7.
   - **Allow legacy HTTP clients** (oprit implicit): vezi mai jos.
   - **Show console window** / **Open agent log**: afișează consola (dacă a fost pornit cu `start_agent.bat --console`) sau deschide jurnalul `%LOCALAPPDATA%\Orbit\agent.log`.
   - **Stop Orbit Companion**: oprește curat serverul, anunțul Bonjour și pictograma din tray.
4. La solicitarea Windows Firewall, permite Python / `OrbitCompanion.exe` în rețeaua **Private**, inclusiv HTTPS **8766** și Bonjour/mDNS **UDP 5353**. Pentru descoperirea inițială, telefonul și PC-ul trebuie să fie în aceeași rețea locală. Permite și **Local Network** pentru Orbit pe iPhone.
5. În onboarding, apasă **Find my PC**, alege PC-ul descoperit și introdu **codul de șase cifre** afișat în dialogul Windows. Codul este valabil **120 de secunde**, pentru o singură încercare de confirmare. După un cod greșit sau expirat, solicită unul nou.
6. Orbit completează automat IP/hostname, tokenurile, certificatul și datele Wake-on-LAN și salvează profilul. Așteaptă inventarul și prima măsurătoare. Pentru alt PC, folosește **Tools → My PCs → Find a PC nearby**. Tokenul fiecărui profil rămâne separat în Keychain, iar dashboardul și favoritele se păstrează per PC.

PC-ul este anunțat prin Bonjour ca serviciu `_orbit._tcp.local.`. Asocierea folosește **SRP-6a, SHA-256 și grupul de 2048 de biți**; răspunsul cu credențiale este criptat cu **AES-GCM** sub o cheie derivată din sesiunea SRP și verifică amprenta certificatului. PIN-ul nu este transmis serverului ca text. Sunt permise cel mult un cod activ, cinci cereri acceptate pe adresă și zece în total în zece minute. Codurile ignorate sunt închise automat la expirare.

După asociere, aplicația folosește **HTTPS/WSS pe 8766** și verifică certificatul exact al PC-ului. Nu revine la HTTP dacă verificarea eșuează. Widgeturile folosesc tot HTTPS, cu acces separat numai pentru citire. Nu publica porturile agentului pe Internet.

**Din 4.7, tot API-ul cere HTTPS.** Portul HTTP **8765** răspunde doar la `GET /api/discover`, la rutele de asociere (care oricum cer HTTPS) și la predarea porturilor între instanța de boot și cea din sesiune (numai loopback). Orice altă cerere HTTP sau WebSocket primește `426 Upgrade Required` („pair the PC again”), înainte ca tokenul să fie citit. Dispozitivele cu o versiune veche a aplicației sau profilurile manuale fără amprentă de certificat trebuie asociate din nou cu **Find my PC**. Dacă ai nevoie temporar de ele, bifează în tray **Allow legacy HTTP clients** (`settings.json` → `security.allowLegacyHTTP`): agentul cere confirmare, scrie un avertisment în jurnal cât timp opțiunea e activă, iar `POST /api/update/apply` rămâne numai pe HTTPS. Debifeaz-o după actualizarea dispozitivelor.

Rutele publice sunt `GET /api/discover` (metadate publice de descoperire) și `POST /api/pair/start`, `POST /api/pair/finish` (asociere numai prin HTTPS). Datele și comenzile cer `Authorization: Bearer <token>`, inclusiv WebSocket. Tokenurile în URL nu sunt acceptate. Widgeturile folosesc un token separat, fără drepturi asupra fișierelor, clipboardului, mixerului sau istoricului.

**Tokenuri per dispozitiv (4.7+).** Fiecare asociere cu cod creează un token de control propriu dispozitivului (răspunsul conține și `deviceID`). Agentul păstrează doar SHA-256 al fiecărui token, cu numele, data asocierii și ultima conectare, în **`%LOCALAPPDATA%\Orbit\devices.json`**. Tokenul comun din `.orbit-token` funcționează în continuare pentru dispozitivele asociate înainte, până îl revoci din **Paired devices**; după aceea e acceptat doar pentru predarea locală între instanțe. API (HTTPS, tokenul principal): `GET /api/paired-devices` (lista, `current` marchează dispozitivul care întreabă, `sharedTokenActive`) și `POST /api/paired-devices/{id}/revoke` (`shared` pentru tokenul comun); funcția apare ca `pairedDevices` în `/api/capabilities`.

**Configurare manuală avansată:** în **Manual configuration** din onboarding sau **My PCs → Add manually**, introdu adresa PC-ului, un token creat cu **Copy manual pairing token...** din tray și **Certificate SHA-256** din **Connection details...**, apoi testează conexiunea. Fără amprentă, aplicația nu trimite tokenul. Adresa se introduce fără `https://` și fără port. Portul securizat implicit este **8766**, configurabil din **Custom agent port**. Această variantă rămâne disponibilă când Bonjour este blocat sau nu traversează rețeaua/VPN-ul.

Certificatul și cheia se generează automat în **`%LOCALAPPDATA%\Orbit\tls\server-cert.pem`** și **`server-key.pem`**. Aceste fișiere persistă între actualizări și nu trebuie copiate în arhive sau pe alte PC-uri. O identitate existentă incompletă sau invalidă produce o eroare explicită; schimbarea intenționată a certificatului cere asociere din nou pe telefon. Dacă adresa IP se schimbă prin DHCP, actualizează adresa din profil; amprenta aceluiași certificat rămâne valabilă și nu trebuie regenerată doar pentru noul IP. O amprentă diferită este refuzată înainte de trimiterea tokenului; verifică identitatea pe PC înainte de reasociere.

Pentru a scoate un dispozitiv, folosește **Paired devices → Revoke**. Tokenul comun se poate regenera și manual: oprește agentul, șterge `.orbit-token` și repornește. Nu distribui fișierul sau capturi ale tokenului.

Login-ul web UI al Sunshine (`.orbit-sunshine-login`) este criptat cu **Windows DPAPI** pentru contul Windows curent (fișierul copiat pe alt PC sau cont nu poate fi citit). Un fișier vechi, necriptat, este criptat automat la prima citire.

## Actualizare și diagnosticare

Această versiune a agentului raportează **4.8.0b2**. Poți verifica și aplica actualizări direct din:
- **System Tray pe PC** → click pe pictograma Orbit → **Check for updates...**
- **Aplicația iOS** → **Tools → Settings → PC Companion Update → Check for Updates on GitHub**
- **Linie de comandă:** `OrbitCompanion.exe --check-updates` sau `python orbit_agent.py --check-updates`

Actualizarea automată instalează **numai release-uri GitHub etichetate și semnate** (niciodată o ramură). Release-ul conține `orbit-update-manifest.json` (versiunea și SHA-256 pentru fiecare fișier) și `orbit-update-manifest.json.sig` (semnătură **Ed25519**). Agentul verifică semnătura cu cheia publică din `orbit_updater.py` (`UPDATE_SIGNING_KEYS`), refuză un manifest pentru altă versiune sau pentru una care nu e mai nouă, și nu scrie nimic dacă un singur fișier din arhivă diferă de manifest. Un release fără aceste fișiere apare în verificare, dar se deschide doar pe GitHub. `.orbit-token`, `.orbit-widget-token`, `.orbit-sunshine-login` și folderul **`%LOCALAPPDATA%\Orbit`** rămân intacte. `POST /api/update/apply` funcționează numai prin HTTPS.

### Publicarea unui release semnat (proprietar)

Cheia privată este pe Mac în **`~/.orbit-signing/orbit-update-ed25519.pem`** (chmod 600, niciodată în repo; fă-i o copie de siguranță offline, fără ea nu mai poți publica actualizări). Cheia publică corespunzătoare este în `UPDATE_SIGNING_KEYS`.

1. Setează `AGENT_VERSION` în `orbit_agent.py` (de exemplu `4.7.0b2` pentru beta, `4.7.0` pentru stabil), rulează testele și fă commit.
2. `python3 tools/sign_release.py` (din rădăcina repo-ului; refuză dacă folderul agentului are modificări necommise sau dacă versiunea diferă de `AGENT_VERSION`). Scrie în `output/release-<versiune>/`: `Orbit-Windows-Agent-<versiune>.zip`, `orbit-update-manifest.json`, `orbit-update-manifest.json.sig`.
3. Pe GitHub creează release-ul cu tag-ul **`pc-v<versiune>`** din același commit și încarcă **toate trei** fișierele. Pentru beta bifează **Set as a pre-release**.
4. Verifică pe un PC: **Check for updates...** trebuie să ofere instalarea automată (fără semnătură, oferă doar pagina release-ului).

Pentru o cheie nouă: adaug-o în `UPDATE_SIGNING_KEYS` lângă cea veche, publică un release semnat cu cheia veche, apoi scoate cheia veche în release-ul următor.

### Actualizări beta

În meniul din System Tray, **Beta updates** (bifabil, imediat sub **Check for updates...**) alege de unde primește PC-ul actualizări:

- **Oprit (implicit, stabil):** Releases de pe GitHub care nu sunt marcate pre-release.
- **Pornit (beta):** în plus, pre-release-urile de pe GitHub. Funcțiile noi ajung aici mai întâi și pot avea buguri. Din 4.7, ramurile `main` și `beta` nu mai sunt surse de actualizare: fiecare beta trebuie publicat ca pre-release semnat.

Prima dată când îl pornești, apare o scurtă explicație (**OK** pornește beta, **Cancel** lasă totul cum era), apoi Orbit caută imediat o actualizare. Alegerea se salvează în **`%LOCALAPPDATA%\Orbit\settings.json`** (secțiunea `updates`) și rămâne după actualizări și reporniri.

Când oprești **Beta updates**, PC-ul **nu revine** la o versiune mai veche: păstrează build-ul beta instalat până apare o versiune stabilă mai nouă (de exemplu, de pe 4.6.0b2 trece direct la 4.6.0). **Connection details...** arată canalul (**Updates: Stable/Beta**). Aplicațiile Orbit primesc canalul în `/api/status` (`updateChannel`) și în răspunsul verificării de actualizări (`channel`); iPhone-ul și Mac-ul afișează un build beta ca **4.6.0 β1** și canalul în ecranul de actualizare al companionului. Aplicațiile Apple nu au comutator de canal: pe iPhone, iPad, Apple Watch, Apple TV și Mac, canalul beta este TestFlight.

**Numerotarea versiunilor** (PEP 440): `4.6.0` este stabilă; `4.6.0a1`, `4.6.0b1`, `4.6.0rc1` sunt alpha 1, beta 1 și release candidate 1 pentru 4.6.0 și se afișează „4.6.0 beta 1”. Pentru același număr, stabila e cea mai nouă: 4.5.2 < 4.6.0a1 < 4.6.0b1 < 4.6.0b2 < 4.6.0rc1 < 4.6.0. Un release cu număr de pre-release publicat fără bifa pre-release nu este oferit PC-urilor stabile. Driverul webcam (Softcam) se descarcă, pentru un build beta, întâi din ramura `beta`, apoi din `main`, tot cu SHA-256 fix.

În Orbit, **Tools → Monitoring Sources** afișează versiunea raportată de agent, sursa senzorilor CPU/GPU, interfețele de rețea și sursa FPS.

Pe PC, după pregătirea dependențelor prin `start_agent.bat`, rulează `check_monitoring.bat` sau:

```powershell
.venv\Scripts\python.exe check_monitoring.py
```

Verificarea citește sursele de monitorizare Afterburner/RTSS și alternativele configurate, fără comenzi de control. Lasă Afterburner și RTSS pornite și deschide jocul pentru verificarea FPS. Dacă folosești LibreHardwareMonitor sau PresentMon, lasă și acea sursă pornită. Nu distribuie tokenurile agentului. Rezultatul ajută la distingerea unui senzor lipsă, a unei aplicații de monitorizare oprite sau a unui joc nedetectat.

## Fișiere și transfer

Tabul **Files** listează discurile locale și folderele rapide ale utilizatorului Windows. **Back / Forward** urmează locurile vizitate și restaurează căutarea/sortarea; **Up** deschide părintele și **Home** revine la locații. Poți căuta după nume în folderul curent, sorta, salva favorite per PC și selecta mai multe intrări. Fiecare rând are un meniu vizibil cu acțiuni. Căutarea nu scanează recursiv întregul disc.

- **Download / Save to Files** descarcă fișiere pe telefon pentru distribuire sau salvare. **Preview** folosește Quick Look pentru tipurile acceptate.
- **Download this folder as ZIP / Download folder as ZIP** pregătește și descarcă întregul folder, inclusiv subfolderele, numele Unicode și directoarele goale. Poți selecta mai multe foldere împreună cu fișiere; fiecare folder devine propriul ZIP. Pregătirea și descărcarea au progres separat și pot fi anulate; originalele nu sunt mutate sau șterse.
- **Upload from Files / Upload photos or videos** trimite fișiere selectate din aplicația Fișiere sau poze/video în folderul deschis pe PC. Progresul, viteza și anularea sunt vizibile în aplicație.
- **New folder**, redenumirea, mutarea și **Recycle** organizează fișierele. Trimiterea în Recycle Bin cere confirmare; Windows poate refuza volumele sau intrările care nu suportă reciclarea. Orbit nu recurge automat la ștergere definitivă.

Agentul folosește permisiunile contului Windows care îl rulează. Nu escaladează la administrator pentru acces la foldere. Tokenurile, identitatea TLS, istoricul privat și modificarea folderului agentului sunt protejate. Linkurile simbolice/junctions, hard linkurile, căile de rețea UNC, căile de dispozitiv și alternate data streams sunt refuzate; deschide direct folderul local original.

| Limită actuală | Valoare / comportament |
| --- | --- |
| Upload | Cel mult **2 GiB/fișier**; scriere temporară și publicare după finalizare |
| Download | Cel mult **16 GiB/fișier** |
| Previzualizare pe telefon | Cel mult **64 MiB/fișier** |
| Coliziune de nume | Eroare; fișierul existent nu este suprascris automat |
| Mutare | Pe același disc; între discuri răspunde **409**, fără modificări |
| Download folder ca ZIP | Cel mult **2 GiB surse / 2 GiB ZIP**, **10.000 intrări** inclusiv directoare, **32 niveluri sub folderul ales** |
| Pregătire ZIP | Cel mult **120 secunde**, două operații active; date temporare expirate după **10 minute** |
| Upload directoare | Nu este inclus; selectează fișierele individual |
| Listare foarte mare | Paginată; maximum 100.000 de intrări scanate într-un folder |

Arhivarea verifică fiecare intrare. Fișierele protejate/inaccesibile, linkurile sau modificările sursei în timpul pregătirii produc eroare pentru întreaga operație; nu sunt omise în tăcere. ZIP-ul temporar este păstrat în stocarea privată Orbit, cu limită de dimensiune și verificarea spațiului liber, și este curățat după transfer/anulare sau expirare. La repornire sunt curățate și arhivele abandonate mai vechi decât intervalul de expirare. PC-ul trebuie să rămână accesibil; salvarea finală pe iPhone se face din meniul de distribuire.

API: `GET /api/files/roots`, `GET /api/files/list`, `GET /api/files/download`, `POST /api/files/upload`, `/mkdir`, `/rename`, `/move`, `/trash`. Pentru foldere: `POST /api/files/archive` cu `{path}` creează o operație; `GET /api/files/archive/{id}` oferă starea/progresul; `GET /api/files/archive/{id}/download` descarcă ZIP-ul gata; `DELETE /api/files/archive/{id}` anulează/curăță operația. Toate cer tokenul principal și HTTPS; tokenul de widget nu acordă acces. Descărcările acceptă intervale de octeți, dar aplicația nu implementează reluarea automată a unui transfer întrerupt. Fișierele de pe telefon sunt temporare până le salvezi prin meniul de distribuire.

## Clipboard și mixer audio

În **Tools → Clipboard**, folosește **Paste from iPhone → Send text to PC** sau **Read PC clipboard → Copy to iPhone**. Sunt acceptate text și linkuri, până la **1 MiB în reprezentarea Unicode Windows**, fără caractere null. Trimiterea înlocuiește textul curent din clipboardul PC-ului; textul gol îl golește. Nu există sincronizare automată sau istoric al clipboardului. Textul afișat pe telefon este șters la ieșirea din ecran sau la schimbarea PC-ului.

În **Tools → Audio mixer**, glisează volumul sau schimbă mute pentru fiecare sesiune Windows Core Audio, inclusiv sesiunile de pe alte ieșiri audio active. O aplicație poate avea mai multe sesiuni; pornește redarea dacă nu apare. Sesiunile dispărute produc o eroare explicită, fără a schimba volumul master. Comenzile sliderului sunt grupate și trimise în ordine; nu coboară întâi volumul la zero. Lista se actualizează cât ecranul este deschis și indică ieșirea curentă.

Ordinea este cea din Windows Task Manager: întâi **aplicațiile** (procese cu o fereastră pe bara de activități; Chrome sau Discord redau sunetul dintr-un proces ajutător al aceluiași executabil, care contează tot ca aplicație), apoi **procesele din fundal**, la final **System sounds**. În fiecare grup, sesiunile care redau acum (`isActive`, starea Active din Core Audio) apar primele. Fiecare rând are numele afișat de mixerul Windows (`displayName`: numele sesiunii sau descrierea executabilului, de exemplu „Google Chrome”) și iconul aplicației.

**Output** permite alegerea unei ieșiri active sau **System default** pentru aplicația respectivă. Agentul verifică sesiunea și momentul creării procesului înainte de fiecare modificare, apoi solicită preferința Windows pentru rolurile console, multimedia și communications. Nu schimbă ieșirea implicită a întregului PC. Windows poate păstra preferința; unele aplicații schimbă dispozitivul numai după repornirea redării sau aplicației, iar cele care aleg explicit propriul dispozitiv o pot ignora. Interfața confirmă salvarea preferinței, nu pretinde că sunetul s-a mutat deja. Dacă o modificare parțială eșuează, agentul încearcă restabilirea rolurilor modificate fără a atinge un PID reutilizat.

Rutarea cere **Windows 10 versiunea 2004/build 19041 sau mai nou ori Windows 11**, plus un vtable oferit printr-unul dintre cele două IID-uri cunoscute. Folosește interfața internă Windows `AudioPolicyConfig`, care nu este un API public Microsoft stabil; activarea și rezultatele sunt verificate, iar versiunile nesuportate afișează motivul. Volumul și mute pot rămâne disponibile fără rutare; alternativ folosește **Windows Settings → System → Sound → Volume mixer**. ABI-ul factual este verificat față de [definițiile originale EarTrumpet](https://github.com/File-New-Project/EarTrumpet/tree/master/EarTrumpet/Interop/MMDeviceAPI), cu [notificarea completă de licență](THIRD_PARTY_NOTICES.md); mecanismul de activare folosește [RoGetActivationFactory documentat de Microsoft](https://learn.microsoft.com/en-us/windows/win32/api/roapi/nf-roapi-rogetactivationfactory). Nu există înlocuire cu o comandă de schimbare a dispozitivului global.

API-urile `GET/PUT /api/clipboard`, `GET /api/audio/sessions`, `POST /api/audio/session`, `GET /api/audio/outputs` și `POST /api/audio/route` cer tokenul principal, HTTPS și o sesiune Windows disponibilă. Rutarea trimite `id`, `expectedCreateTime` și `deviceID`; `deviceID` gol înseamnă revenire la preferința System default a aplicației. Nu salvează textul clipboardului pe disc.

Sesiunile audio (agent 4.4+) au și `displayName`, `isActive`, `kind` (`app`, `background` sau `system`) și `iconID`.

**Default Devices** (agent 4.6.0+, feature `audioDefaults`) schimbă, numai la cererea explicită a utilizatorului, dispozitivul implicit al Windows pentru ieșire sau intrare, pentru toate cele trei roluri (console, multimedia, communications), ca selectorul din quick settings. Rutarea per aplicație de mai sus rămâne separată și nu schimbă niciodată dispozitivul implicit. `GET /api/audio/devices` întoarce `outputs` și `inputs` (dispozitivele active, cu `id`, `name`, `isDefault` = rolul console, `isDefaultCommunication`); `POST /api/audio/default` cu `{"flow": "output" | "input", "deviceID": "..."}` schimbă implicitul și întoarce listele noi. Un dispozitiv deconectat între timp dă 409. Folosește `AudioUtilities.SetDefaultDevice` din pycaw (interfața internă Windows `IPolicyConfig`, nedocumentată public de Microsoft); dacă Windows refuză, agentul răspunde 503 cu trimitere la Windows Settings → System → Sound. Cere tokenul principal și HTTPS.

## Mod de afișare (Win+P)

`orbit_display_mode.py` (feature `displayMode`) alege din aplicații unul dintre modurile Win+P: `internal` (PC screen only), `clone` (Duplicate), `extend` (Extend), `external` (Second screen only). `GET /api/display/mode` întoarce `available`, `reason`, `mode` (null pentru o aranjare făcută manual, în afara celor patru) și `displays` (fiecare monitor pe care Windows îl poate folosi: `name`, `connection`, `active`, `builtIn`, `virtual`). `POST /api/display/mode` cu `{"mode": "extend"}` apelează `SetDisplayConfig(SDC_APPLY | SDC_TOPOLOGY_*)`, exact ca panoul Win+P, care reține aranjarea fiecărui mod, și întoarce starea nouă. Agentul refuză (409) înainte de Windows orice mod în afară de `internal` cu un singur monitor și `external` când celălalt monitor e doar virtual (Virtual Display Driver sau SudoVDA), ca să nu stingă monitorul real. Ecranul de blocare sau modul `--boot` dau 409 cu motivul. Cere tokenul principal și HTTPS.

## Sesiuni, grafice și mai multe PC-uri

**Tools → Sessions & graphs** înregistrează automat jocurile detectate; **+** începe o sesiune manuală pentru desktop. Înregistrarea manuală are prioritate și trebuie oprită din ecran sau prin închiderea agentului. Înregistrarea continuă dacă telefonul se deconectează. **Stop recording** nu repornește imediat o sesiune pentru același joc încă activ; o nouă pornire/detectare de joc permite o sesiune nouă.

Agentul salvează o mostră la **5 secunde**, până la **30 de zile / 100 de sesiuni**. Graficele interactive includ FPS, încărcare CPU/GPU, temperaturi, putere, RAM, VRAM și trafic. Mediile și vârfurile folosesc toate mostrele reținute și numai senzorii disponibili; graficele lungi afișează o selecție de puncte reale. Întreruperile și senzorii lipsă rămân goluri. Nu se calculează 1% low sau distribuția tuturor cadrelor din aceste mostre periodice. După o oprire neprevăzută, sesiunea veche este marcată **Interrupted**, cu durata până la ultima mostră salvată.

Istoricul rămâne în **`%LOCALAPPDATA%\Orbit\history.sqlite3`**. Reține metrici de monitorizare, nume de sesiune și procesul jocului, fără conținut clipboard, fișiere sau tokenuri. Sesiunile încheiate pot fi șterse cu confirmare de pe telefon. API-ul HTTPS cu tokenul principal: `GET /api/history/sessions`, `POST /api/history/start`, `POST /api/history/stop`, `GET/DELETE /api/history/sessions/{id}`.

**Tools → My PCs** păstrează mai multe profiluri pe telefon: nume, adresă, porturi, certificat și setări Wake-on-LAN, inclusiv calculul automat al broadcastului. **Find a PC nearby** asociază automat un calculator cu PIN-ul afișat pe Windows; **Add manually** păstrează configurarea avansată. Tokenul fiecărui PC este separat în Keychain. Profilurile manuale existente pot fi editate sau reasociate prin cod. Dashboardul și favoritele sunt separate între PC-uri. Ștergerea unui profil nu șterge fișierele sau istoricul de pe calculator.

## Ce se detectează

- Windows CIM: procesor și număr de nuclee/thread-uri, placă de bază și BIOS, module RAM, plăci video și drivere, discuri fizice, sistem de operare.
- psutil: utilizare CPU, RAM, spațiul volumului de sistem, uptime, volume, adaptoare, trafic download/upload și activitate read/write a discurilor.
- NVIDIA `nvidia-smi`, când este disponibil în PATH: temperatură, încărcare, putere, VRAM utilizată/totală și ventilator în procente, când sunt suportate. Cu mai multe GPU-uri, dashboard-ul monitorizează primul GPU NVIDIA; inventarul listează toate plăcile detectate.
- MSI Afterburner, prin memoria partajată locală: senzori CPU/GPU activați în **Monitoring**, când numele, unitatea și componenta pot fi identificate. Nu necesită server web sau export CSV. RTSS oferă separat FPS pentru jocurile detectate.
- [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor), alternativă opțională: temperatură CPU package/Tctl/Tdie sau cel mai cald nucleu măsurat când lipsește package, putere CPU package, media frecvențelor nucleelor, CPU fan identificat explicit și lichid/coolant. Poate oferi și temperatură, încărcare, putere, ventilator și VRAM GPU AMD/Intel/NVIDIA, când placa și senzorii le expun.
- [HWiNFO](https://www.hwinfo.com), sursă opțională de senzori prin memoria partajată `Global\HWiNFO_SENS_SM2`: temperaturi CPU/GPU (și hotspot), putere, frecvențe, ventilatoare, temperaturi de discuri și placă, tensiuni cheie. Orbit citește memoria numai pentru citire; vezi [HWiNFO](#alternativă-hwinfo-memorie-partajată).

### MSI Afterburner + RTSS (recomandat)

Conexiunea este **locală și automată**, prin memoria partajată a programelor Windows. Telefonul comunică doar cu Orbit Agent, prin IP-ul, portul și tokenul deja configurate. Nu există o cheie MSI de introdus în Orbit și nu trebuie exportat un CSV pentru RTSS.

1. Descarcă [MSI Afterburner de pe pagina oficială MSI](https://www.msi.com/Landing/afterburner/graphics-cards). La instalare, include **RivaTuner Statistics Server (RTSS)**. Pornește ambele programe în aceeași sesiune Windows ca agentul.
2. În **Afterburner → Settings → Monitoring**, bifează graficele dorite în **Active hardware monitoring graphs**, de exemplu **CPU temperature**, **GPU temperature**, **GPU usage**, **Memory usage**, **Framerate** și **Frametime**, în funcție de ce apare pe PC-ul tău. Apasă **Apply**. Graficul trebuie să aibă o valoare curentă în Afterburner. **Show in On-Screen Display** este opțional pentru afișarea pe PC. Vezi [ghidul MSI pentru monitorizare](https://www.msi.com/blog/msi-afterburner-on-screen-display/).
3. Deschide RTSS din system tray și setează **Application detection level → Low** pentru joc. Pentru o verificare vizuală, poți activa temporar **Show own statistics**; nu este nevoie să lași overlay-ul vizibil pe ecran pentru Orbit.
4. Actualizează agentul complet la **4.6.0**, pornește `start_agent.bat` și deschide jocul. Nu seta `ORBIT_PRESENTMON_CSV` pentru această metodă. Păstrează Afterburner și RTSS pornite pe durata sesiunii.
5. În Orbit, verifică **Tools → Monitoring sources**: sursa senzorilor poate indica MSI Afterburner, iar sursa FPS trebuie să indice RTSS când există cadre recente. GPU NVIDIA poate continua să folosească `nvidia-smi`, care are prioritate. Adaugă cardul **Game frame rate** din **Customize dashboard**. **Tools → Settings → Set up FPS** include acești pași.

**Dacă nu apare o valoare:** verifică întâi că ea există în Afterburner sau în statisticile RTSS. Unele jocuri, API-uri grafice ori sisteme anti-cheat blochează detectarea RTSS; integrarea nu garantează compatibilitatea cu fiecare joc. Pentru un executabil nerecunoscut, setează `ORBIT_GAME_PROCESSES` înainte de pornirea agentului. Datele vechi nu sunt afișate ca măsurători noi după oprirea sursei sau a jocului. PresentMon rămâne o alternativă pentru FPS, descrisă mai jos.

**Limite senzori:** Orbit preia numai senzori identificați și unități compatibile. O citire **Power** în **%** nu devine consum în wați. VRAM utilizată nu dovedește capacitatea totală, iar un ventilator generic nu devine automat CPU fan. Senzorii dezactivați, lipsă sau incompatibili rămân indisponibili. Pentru senzori suplimentari poți porni și LibreHardwareMonitor. Nu este necesară modificarea frecvențelor sau voltajelor în Afterburner pentru monitorizare.

### Alternativă: temperaturi cu LibreHardwareMonitor

**LibreHardwareMonitor 0.9.5+ a eliminat WMI** odată cu trecerea la .NET 10; comanda veche `Get-CimInstance` nu mai este suficientă. Dezvoltatorii recomandă integrarea bibliotecii sau endpoint-ul HTTP în [explicația oficială](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/issues/2143). Orbit folosește HTTP local.

1. Pornește LibreHardwareMonitor și verifică dacă temperaturile apar în fereastra lui. Dacă lipsesc și acolo, pornește-l ca administrator și verifică suportul pentru componente.
2. Activează **Options → Remote Web Server → Run**, pe portul **8085**. Păstrează LibreHardwareMonitor deschis. Pentru acest acces local, nu este nevoie să expui serverul pe Internet.
3. În browserul **PC-ului**, deschide `http://127.0.0.1:8085/data.json`; trebuie să apară date JSON. Orbit cere acces HTTP local fără autentificare suplimentară. Dacă ai activat autentificare în serverul LibreHardwareMonitor, accesul agentului va fi refuzat.
4. Repornește agentul și verifică **Tools → Monitoring sources** pe telefon. Dacă folosești alt port, setează înainte de pornire, de exemplu `$env:ORBIT_LHM_URL = 'http://127.0.0.1:8086/data.json'`.

`ORBIT_LHM_URL` acceptă numai HTTP pe `127.0.0.1`, `localhost` sau `::1`. Agentul citește valorile curente din `data.json`, inclusiv schema veche cu valori formatate. Folosește grade Celsius în API, chiar dacă LibreHardwareMonitor afișează Fahrenheit. Pentru versiunile vechi, este păstrată citirea WMI din `root/LibreHardwareMonitor` sau `root/OpenHardwareMonitor` când sursa HTTP nu este disponibilă. Agentul nu instalează drivere de senzori.

Senzorii necunoscuți rămân **indisponibili**, fără estimări din încărcare. `nvidia-smi` are prioritate pentru GPU; când nu returnează o placă, se poate folosi un singur GPU din MSI Afterburner sau LibreHardwareMonitor. Datele a două plăci sau două surse GPU nu se combină. Temperatura GPU folosește senzorul core, fără a-l înlocui cu temperatura memoriei sau hotspot. VRAM din `Win32_VideoController.AdapterRAM` nu este folosită deoarece câmpul de 32 de biți poate trunchia capacitățile mari. Modelul coolerului, sursa și carcasa pot necesita completare manuală.

**Consum:** `cpuPowerWatts` folosește un singur senzor CPU package pentru un singur procesor; nu însumează package, nuclee și platformă. `gpuPowerWatts` provine din sursa GPU afișată. Niciuna dintre valori, nici suma lor, nu reprezintă consumul întregului PC la priză.

**Frecvență și ventilatoare:** sursa frecvenței live este afișată; media nucleelor măsurată de LibreHardwareMonitor include sursa `LibreHardwareMonitor · core average`. Dacă lipsește, frecvența nominală Windows este etichetată `System · nominal clock`. Un senzor generic „Fan #1” sau o pompă nu este atribuit automat procesorului. Ventilatorul CPU este în RPM, cel GPU în procente când există un senzor potrivit.

**Debite:** traficul de rețea și activitatea discurilor sunt diferențe între contoarele dispozitivelor, în MB/s zecimali. Interfețele active sunt selectate automat, excluzând loopback-ul și adaptoarele virtuale/tunel identificate pentru a reduce dublarea traficului. Nu reprezintă un test de viteză Internet. Conectarea sau resetarea unui dispozitiv reinițializează doar contorul său; celelalte continuă să raporteze. Calculele păstrează precizia contoarelor mari, iar aplicația afișează traficul mic în B/s sau KB/s. Prima citire a unui contor rămâne indisponibilă până la următoarea măsurătoare.

Pentru alegerea exactă a adaptorului, rulează de exemplu `$env:ORBIT_NETWORK_INTERFACE = 'Ethernet'` înainte de `start_agent.bat`. Folosește numele real din Windows (`Get-NetAdapter`); potrivirea ignoră majusculele. Poți selecta explicit și un VPN dacă dorești să măsori acea interfață. Un nume greșit produce trafic indisponibil; adaptorul ales apare în **Monitoring sources**.

Capacitățile folosesc puteri de 1024 (GiB/TiB), chiar dacă numele istorice ale câmpurilor API conțin `GB`/`TB`. `ssdUsedTB` și `ssdTotalTB` descriu **volumul de sistem**. Inventarul static se recitește la repornirea agentului.

În iOS, **Customize dashboard** permite alegerea și reordonarea celor 17 carduri în una sau două coloane. Configurația se păstrează separat pentru fiecare PC.

### Alternativă: HWiNFO (memorie partajată)

HWiNFO vede mai mulți senzori decât celelalte surse (hotspot GPU, tensiuni, temperaturi de discuri și placă, toate ventilatoarele). Orbit îl poate folosi ca sursă de senzori, local, fără server web.

1. Instalează [HWiNFO64](https://www.hwinfo.com/download/) și pornește-l (modul **Sensors-only** este suficient), în aceeași sesiune Windows ca agentul.
2. În **Settings** din HWiNFO bifează **Shared Memory Support** și păstrează HWiNFO pornit. Opțiunea este oprită implicit.
3. În Orbit, **Settings → PC → Sensors & FPS → Sensor source** alege:
   - **Automatic** (implicit): HWiNFO când partajează date proaspete, altfel MSI Afterburner / LibreHardwareMonitor / senzorii sistemului, ca până acum.
   - **HWiNFO**: numai HWiNFO. Dacă HWiNFO nu partajează, citirile rămân goale și ecranul spune de ce, fără valori vechi.
   - **Standard**: nu folosește HWiNFO.
4. **Settings → PC → Sensors & FPS → All sensors** listează toți senzorii din HWiNFO, grupați, cu valori live. Orice senzor de acolo poate deveni un inel sau un câmp în **PC → Readings** (până la 64 urmăriți odată).

**FPS din HWiNFO:** dacă RTSS și PresentMon nu dau nimic, agentul ia FPS-ul din senzorul **Framerate** al HWiNFO, pentru jocul detectat.

**Limita versiunii gratuite:** HWiNFO64 fără licență Pro oprește memoria partajată după aproximativ **12 ore** (apare o notificare în HWiNFO). Atunci Orbit afișează că HWiNFO nu mai partajează și, în modul Automatic, revine singur la celelalte surse. Pentru a continua: oprește și repornește **Shared Memory Support**, repornește HWiNFO sau folosește HWiNFO Pro. Citirile se consideră proaspete doar dacă HWiNFO și-a actualizat senzorii în ultimele ~10 secunde.

**Cum se alege fiecare valoare:** temperatura CPU din **CPU Package** (sau Tctl/Tdie), puterea din **CPU Package Power** / **CPU PPT**, frecvența ca medie a **Core N Clock**, GPU-ul de pe o singură placă (discretă înaintea celei integrate, NVIDIA înaintea AMD/Intel). Senzorul „CPU” de pe placa de bază (temperatura soclului) nu devine temperatura procesorului, iar un ventilator generic nu devine CPU fan. Capacitatea totală a VRAM nu există în HWiNFO și nu este estimată. `nvidia-smi` rămâne sursa principală pentru GPU NVIDIA, ca la celelalte surse.

**API:** `GET /api/sensors` (token + HTTPS) întoarce sursa activă, starea HWiNFO și toți senzorii pe grupuri; `GET /api/sensors/readings?ids=a,b` (agent 4.8.0b1+, capacitatea `sensorReadings`) întoarce numai senzorii ceruți, cu valoarea curentă, minimul, maximul și media, ca aplicația să nu descarce toată lista la fiecare citire; `GET`/`PUT /api/sensors/source` citește și schimbă setarea (`auto`, `hwinfo`, `builtin`, salvată pe PC în `settings.json`, secțiunea `sensors`). Capacitățile `sensors` și `hwinfo` apar în `GET /api/capabilities`. `python check_monitoring.py` sau `python orbit_hwinfo.py` arată pe PC-ul real ce vede agentul.

**Licență HWiNFO:** Orbit nu distribuie fișiere sau antete HWiNFO; deschide doar memoria partajată a unui HWiNFO instalat de utilizator. HWiNFO este gratuit pentru uz personal, necomercial, cu limita de 12 ore pe Shared Memory; utilizarea comercială sau fără limită necesită HWiNFO Pro ([hwinfo.com/licenses](https://www.hwinfo.com/licenses/)). Verifică termenii de licență înainte de a distribui o versiune care activează HWiNFO implicit.

## Volum fluid

Sliderul folosește direct Windows Core Audio (`SetMasterVolumeLevelScalar`), la nivelul solicitat. Nu mai trimite o serie de taste care coborau mai întâi volumul la zero. COM este inițializat pe firul cererii și eliberat după utilizare; sunt suportate obiectele moderne și vechi pycaw.

Dacă PC-ul nu are un dispozitiv audio activ sau pycaw nu poate comunica cu el, agentul anunță `volumeAvailable: false`, iar comanda răspunde cu eroare 503. Nu simulează că volumul a fost schimbat. Selectează ieșirea audio corectă în Windows și repornește agentul dacă este necesar.

## FPS real cu PresentMon (opțional)

Orbit nu estimează FPS din utilizarea GPU. RTSS are prioritate; dacă nu există o citire RTSS recentă pentru joc, agentul poate citi capturi CSV realizate de [PresentMon Console](https://github.com/GameTechDev/PresentMon/releases), un instrument separat și gratuit. Pentru instalare și opțiuni, vezi [documentația oficială Console](https://github.com/GameTechDev/PresentMon/blob/main/README-ConsoleApplication.md).

Variabila recomandată este **`ORBIT_PRESENTMON_CSV`**. Numele folosit anterior din greșeală, `ORBIT_PRESENTATION_CSV`, este acceptat ca alias de compatibilitate dacă variabila recomandată nu este setată. Aceasta îi spune agentului unde să citească; **PresentMon trebuie pornit separat** ca să creeze și să actualizeze CSV-ul. Agentul nu îl descarcă și nu pornește automat captura.

1. Descarcă executabilul **Console x64** potrivit PC-ului din pagina de releases. În File Explorer, deschide folderul descărcării și alege **Open in Terminal**; folosește PowerShell.
2. Pornește jocul și găsește executabilul său în **Task Manager → Details**, de exemplu `example.exe`. Creează folderul pentru captură:

   ```powershell
   New-Item -ItemType Directory -Force -Path 'C:\Orbit' | Out-Null
   ```

3. Pornește captura în aceeași fereastră PowerShell. Înlocuiește numele executabilului PresentMon cu fișierul descărcat și `example.exe` cu **procesul real al jocului**:

   ```powershell
   .\PresentMon-2.3.1-x64.exe --process_name example.exe --output_file C:\Orbit\presentmon.csv --v1_metrics --no_console_stats
   ```

   Numele `PresentMon-2.3.1-x64.exe` este un exemplu, nu o versiune obligatorie. Opțiunile `--process_name`, `--output_file`, `--v1_metrics` și `--no_console_stats` sunt descrise în [documentația oficială](https://github.com/GameTechDev/PresentMon/blob/main/README-ConsoleApplication.md). Lasă captura activă. Exemplul folosește `--v1_metrics` pentru o schemă ușor de verificat; sunt acceptate și formatul implicit actual sau `--v2_metrics`, descrise mai jos. Evită `--qpc_time`, `--date_time`, `--multi_csv` și exporturile unor sesiuni vechi. Dacă PresentMon refuză accesul la ETW, pornește doar PresentMon ca administrator sau configurează grupul Windows Performance Log Users conform documentației sale.
4. Dacă agentul rulează deja, oprește-l cu **Ctrl+C**. Deschide un **al doilea PowerShell** în folderul `Orbit-Windows-Agent`, apoi rulează:

   ```powershell
   $env:ORBIT_PRESENTMON_CSV = 'C:\Orbit\presentmon.csv'
   $env:ORBIT_GAME_PROCESSES = 'example.exe;another-game.exe'
   .\start_agent.bat
   ```

5. Revino în Orbit pe telefon. Cardul FPS apare când jocul este detectat și fișierul conține cadre recente pentru procesul său. Pentru verificare rapidă în PowerShell, `Get-Item 'C:\Orbit\presentmon.csv'` trebuie să arate un fișier care continuă să fie actualizat. Închide captura cu **Ctrl+C** la finalul sesiunii.

Variabilele `$env:` se aplică numai acelei ferestre PowerShell și proceselor pornite din ea. La următoarea sesiune, repetă pasul 4. Dacă vrei configurare permanentă, adaugă `ORBIT_PRESENTMON_CSV` și, dacă este necesar, `ORBIT_GAME_PROCESSES` în **Windows → Edit environment variables for your account → User variables**, apoi deschide o fereastră nouă și repornește agentul. Calea trebuie să coincidă exact cu `--output_file`.

`ORBIT_GAME_PROCESSES` este o listă de executabile separate prin `;`. Jocurile din directoare `steamapps/common`, `Epic Games` și `GOG Games` sunt recunoscute și automat. Aceasta este o euristică: pentru jocuri instalate în alte directoare sau procese cu nume neobișnuite, configurează lista explicit. Dintre mai multe jocuri active este preferat cel din prim-plan, apoi cel pornit cel mai recent. Un joc nu este considerat pornit doar pentru că ai apăsat Launch.

**Ce nu este joc:** programele instalate prin Steam lângă jocuri (Wallpaper Engine, SteamVR, Lossless Scaling, Soundpad, OBS, Blender și altele) nu apar ca joc deschis, nu intră în FPS, în rezumat sau în istoricul de joc și nu sunt listate în bibliotecă. Agentul le recunoaște după executabil, după folder și după tipul pe care Steam însuși îl dă aplicației (`Application`, `Tool`, `Config`…). `ORBIT_NOT_GAME_PROCESSES` adaugă altele, separate prin `;`; dacă un executabil apare și în `ORBIT_GAME_PROCESSES`, rămâne joc.

**Formate CSV acceptate**, fără diferențiere între majuscule și minuscule; toate cer `Application`, `ProcessID` și `SwapChainAddress`:

| Format | Timp și interval | Sursa afișată |
| --- | --- | --- |
| v1 (`--v1_metrics`) | `TimeInSeconds` sau `TimeInMs`, cu `MsBetweenPresents` | `PresentMon · application FPS` |
| Formatul implicit actual | `CPUStartTime` în milisecunde, cu `MsBetweenPresents` | `PresentMon · application FPS` |
| v2 (`--v2_metrics`) | `CPUStartTime` în milisecunde, cu `FrameTime` | `PresentMon · CPU frame FPS` |

Sunt recunoscute și variante explicite ale coloanei de timp în secunde/milisecunde. Timpii QPC brut (`CPUStartQPC`) și datele calendaristice (`CPUStartDateTime`) nu sunt acceptate; folosește exportul normal fără `--qpc_time`/`--date_time`. Opțiunile și semnificația coloanelor sunt descrise în [documentația PresentMon Console](https://github.com/GameTechDev/PresentMon/blob/main/README-ConsoleApplication.md).

Valoarea se calculează ca `1000 / media intervalelor în milisecunde`, pe aproximativ ultimele două secunde. `MsBetweenPresents` măsoară intervalele dintre prezentările aplicației; `FrameTime` din v2 descrie ritmul cadrelor CPU, de aceea are o etichetă distinctă. Niciuna nu garantează FPS-ul ecranului, al streamingului sau numărul total de cadre generate prin DLSS/FSR.

Citirea izolează procesul, PID-ul și swap chain-ul cu cele mai multe cadre, ignoră înregistrările parțiale/invalide și cadrele marcate ca generate/repetate. Un joc în prim-plan aflat în captura live poate fi recunoscut și când nu este instalat într-o bibliotecă uzuală. Pentru procese neobișnuite, folosește `ORBIT_GAME_PROCESSES`. Aplicațiile desktop obișnuite, launcherele și browserele nu sunt alese automat drept jocuri.

Dacă nu mai avansează cadrele procesului timp de peste cinci secunde, FPS devine indisponibil chiar dacă alte aplicații continuă să scrie în același CSV. **Tools → Monitoring sources** și pagina **Set up FPS** arată motivul: cale lipsă, fișier necitibil, format incompatibil, joc nedetectat sau captură oprită. Capturile pot crește pe disc; oprește PresentMon după sesiune și șterge/rotește CSV-ul înainte de următoarea.

## Widgeturi cu acces numai pentru citire

1. Actualizează agentul și aplicația iOS împreună, apoi asociază PC-ul prin **Find my PC**. Accesul pentru widgeturi este pregătit automat.
2. În Xcode, aplicația și extensia **OrbitWidgets** trebuie să aibă același **App Group înregistrat și semnat**, cu `ORBIT_APP_GROUP_IDENTIFIER` configurat corect; vezi [ghidul de semnare](../Orbit-iOS/WIDGETS.md#testare-gratuită).
3. Adaugă un widget Orbit pe iPhone. Prin **Edit Widget → PC**, alege unul dintre calculatoarele asociate. Nu introduci adresa, portul sau tokenul. Dacă accesul necesită refacere, folosește **Tools → Widgets & Siri → Sync Widget Credentials** în timp ce PC-ul este conectat.

Agentul generează automat `.orbit-widget-token`, un secret diferit de `.orbit-token`. `POST /api/widget/pairing` necesită **tokenul principal de control** și returnează tokenul pentru widgeturi. `GET /api/widget/status` acceptă **numai tokenul de widget**, prin antet Bearer, și oferă un rezumat de telemetrie fără comenzi sau inventar complet. Tokenul de widget nu autorizează controlul PC-ului sau accesul la Task Manager.

Widgeturile citesc direct agentul prin **HTTPS** (la adresa PC-ului, apoi la Secondary IP) și verifică certificatul PC-ului. App Group partajează profilurile și tokenul read-only, în Keychain-ul grupului; tokenul principal este păstrat acolo pentru butoanele care trimit comenzi (Power On, Sleep și Shut Down, cu Orbit Pro, și **Buttons**). Sunt disponibile Overview, Gaming, Power, Temperatures, Cooling, Storage, Network și un singur indicator la alegere, cu teme proprii. Afișează ora capturii; după **3 minute** valorile apar estompate, iar dacă PC-ul nu răspunde rămâne ultima citire, estompată, până la **24 de ore**. Solicită o actualizare după 10 minute, dar iOS stabilește programarea efectivă; nu oferă monitorizare continuă.

**Tools → Live Activity** configurează separat profilul Overview/Gaming/Power, stilul Standard/Minimal/Detailed, indicatorul compact, accentul și intervalul **5/10/15 secunde**. Actualizările locale depind de aplicația activă; după trei intervale fără date noi, valorile rămân afișate estompat, cu ora ultimei citiri. iOS poate suspenda aplicația; intervalul ales nu îi acordă rulare permanentă în fundal. Butonul ✕ din insula extinsă sau din stilul Detailed oprește activitatea. Vezi [ghidul iOS](../Orbit-iOS/WIDGETS.md).

Pentru revocarea widgeturilor, oprește agentul, șterge `.orbit-widget-token` și repornește. În aplicație, refă accesul widgeturilor pentru PC-ul respectiv; instanțele care îl selectează vor folosi accesul reînnoit. Tokenul principal rămâne separat. Nu distribui fișierele tokenurilor.

**Tools → Appearance** oferă stilurile **Improved / Classic**, temele Ocean, Aurora, Violet, Ember și Graphite, un accent comun pentru cardurile de metrici și reducerea luminii de fundal. Aspectul se configurează pe iPhone; nu schimbă senzorii sau serviciile Windows.

## Task Manager de pe telefon

În Orbit, deschide **Task Manager** pentru lista proceselor, caută după nume/PID și sortează numeric descrescător după **CPU, GPU, RAM sau VRAM**, ori alfabetic după nume. Apar separat memoria GPU dedicată (**VRAM**) și memoria GPU partajată din RAM. Un proces nou poate avea CPU/GPU indisponibil până la o măsurătoare ulterioară; consumul nu este inventat dintr-o singură citire. Reîmprospătarea se face cât ecranul este deschis.

Citirile GPU folosesc direct Windows **PDH**, fără Afterburner sau PresentMon: `GPU Engine(*)\Utilization Percentage` și `GPU Process Memory(*)\Dedicated Usage` / `Shared Usage`. Sunt necesare contoarele disponibile în driver și **WDDM 2.0 sau mai nou**. Procentul afișat este cel al celui mai ocupat motor GPU al procesului, conform [metodei explicate de echipa Microsoft DirectX](https://devblogs.microsoft.com/directx/gpus-in-the-task-manager/), nu suma motoarelor. Căile sunt neutre față de limba Windows prin [PdhAddEnglishCounterW](https://learn.microsoft.com/en-us/windows/win32/api/pdh/nf-pdh-pdhaddenglishcounterw), iar mostrele folosesc [PdhGetFormattedCounterArrayW](https://learn.microsoft.com/en-us/windows/win32/api/pdh/nf-pdh-pdhgetformattedcounterarrayw), cu dimensiuni și stări validate.

`—` înseamnă că nu există o mostră validă pentru proces/driver, nu un zero estimat. Contoarele sunt amorsate pentru fiecare identitate PID + createTime, iar identitatea este reverificată înainte de atașarea datelor GPU. Memoria per proces poate include alocări partajate între aplicații, deci suma rândurilor poate depăși memoria fizică folosită. Microsoft documentează și [o problemă a contoarelor GPU Process Memory pe anumite sisteme Windows 10](https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/gpu-process-memory-counters-report-wrong-value); aceste citiri sunt valorile Windows, nu o măsurare independentă a VRAM.

**End task** necesită confirmare. Pe Windows, terminarea unui proces este forțată și nu garantează salvarea documentelor sau închiderea ordonată a aplicației. Procesele critice de sistem și agentul Orbit sunt protejate. Nu există terminare automată sau comandă de închidere a tuturor proceselor.

API-ul folosește `GET /api/processes` și `POST /api/processes/{pid}/terminate`, ambele cu tokenul principal de control. Cererea de terminare transmite și momentul creării procesului (`createTime` din lista primită) și acceptă opțiunea `force`. Agentul verifică PID-ul împreună cu momentul creării înainte de terminare; un PID reutilizat nu este suficient pentru a autoriza închiderea noului proces. Lipsa permisiunilor, procesele protejate sau o listă devenită veche produc o eroare explicită; reîmprospătează lista și verifică procesul. Nu trimite comenzi de terminare cu tokenul de widget.

### Iconuri pentru aplicații

Rândurile din `GET /api/processes` și `GET /api/audio/sessions` au un `iconID` opac: un HMAC al căii executabilului, cu o cheie care există doar în procesul agentului, deci căile nu pleacă de pe PC. `GET /api/icons?ids=a,b,c` (tokenul principal, maximum 48 de ID-uri) răspunde cu `{"icons": {"<id>": "<PNG base64>" | null}, "size": 128}`: `null` înseamnă că fișierul nu are icon propriu, iar ID-urile pe care agentul nu le-a listat lipsesc din răspuns. Iconul vine din resursa executabilului ([SHDefExtractIconW](https://learn.microsoft.com/en-us/windows/win32/api/shlobj_core/nf-shlobj_core-shdefextracticonw)), din iconul declarat de sesiunea audio (System sounds folosește difuzorul din `AudioSrv.dll`, ca mixerul Windows) sau, pentru aplicațiile din Microsoft Store fără icon în executabil, din logo-ul declarat în `AppxManifest.xml`. Iconurile sunt extrase la prima cerere și păstrate în memorie cât rulează agentul.

## Wake-on-LAN și comenzi

Activează Wake-on-LAN în BIOS/UEFI și opțiunea **Wake on Magic Packet** a adaptorului de rețea în Windows. De obicei funcționează cel mai bine prin Ethernet. În funcție de placă, alimentare, Fast Startup și setările de economisire a energiei, pornirea din shutdown poate să nu fie posibilă; testează întâi din sleep. Agentul sincronizează IP, MAC și broadcast pentru adaptorul activ. Dacă VPN-ul schimbă adaptorul implicit, verifică manual că MAC-ul configurat în aplicație aparține adaptorului fizic Ethernet.

**Shut Down și Restart cu 30 de secunde de avertizare.** Din aplicații, Shut Down și Restart pornesc avertismentul Windows de 30 de secunde (`shutdown /s|/r /t 30`, cu un mesaj despre Orbit), ca persoana de la PC să vadă ce urmează. Răspunsul la `POST /api/action/shutdown` și `/restart` conține `"countdownSeconds": 30`, iar `GET /api/status` și `GET /api/watch/summary` raportează numărătoarea în curs ca `powerCountdown` (`{"action": "shutdown|restart", "remainingSeconds": 27, "endsAt": "…Z"}`, altfel `null`), așa că iPhone-ul, iPad-ul, Mac-ul, Apple TV și Apple Watch arată „Shutting down in 0:27” cu **Cancel**, indiferent de pe ce dispozitiv a pornit. `POST /api/power/cancel` rulează `shutdown /a` și cere tokenul principal, ca `/api/action` (cine poate opri PC-ul poate și anula); răspunde `409` când nu mai așteaptă nimic. Funcția apare ca `powerCountdown` în `/api/capabilities`. Sleep rămâne imediat, iar automatizările (**Power after** și butoanele personalizate) păstrează întârzierea scurtă de 3 secunde. O oprire programată direct pe PC nu apare în aplicații, dar Cancel o oprește și pe ea. Dacă e configurat releul de notificări, după Cancel agentul îi trimite imediat un heartbeat, ca alerta „PC offline” să funcționeze din nou.

Comenzile Windows raportează erori când nu se pot executa. HDR trimite scurtătura Win+Alt+B, dar starea HDR nu poate fi verificată de această versiune și rămâne necunoscută. „Close game” trimite o cerere de închidere numai jocului detectat și aflat în prim-plan. Butoanele gamepad sunt mapări de tastatură, nu un controller XInput virtual. Tastatura suportă caracterele din layout-ul Windows activ; caracterele nereprezentabile sunt respinse explicit.

Biblioteca Sunshine este citită din fișierele locale de configurare. Streaming-ul propriu-zis (video, audio, controller) se face direct între aplicație și Sunshine, prin protocolul Moonlight; agentul ajută doar la asociere și la pornire: `GET /api/sunshine/info` raportează porturile, dacă Sunshine rulează, `canSubmitPin` și `canStart`; `POST /api/sunshine/credentials` (JSON `username`/`password`) salvează login-ul web UI al Sunshine în `.orbit-sunshine-login`, lângă token, iar `DELETE` îl șterge; `POST /api/sunshine/pin?pin=1234&name=…` introduce PIN-ul de asociere prin API-ul local al Sunshine (`https://127.0.0.1:<port+1>/api/pin`, Basic auth cu login-ul salvat); `POST /api/sunshine/start` pornește `sunshine.exe` din Program Files când nu rulează. `POST /api/sunshine/launch` rămâne pentru pornirea comenzii unei intrări fără stream. Fluxul `/ws/stream` din Orbit este o **previzualizare JPEG a ecranului**, fără audio.

### Stream pe tot ecranul și al doilea ecran (Virtual Display Driver)

Ca un stream să umple ecranul unui iPhone, iPad sau Mac fără benzi negre, PC-ul are nevoie de un monitor care poate trece exact la acea rezoluție: instalează gratuit [Virtual Display Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver) (MIT) cu `winget install -e --id VirtualDrivers.Virtual-Display-Driver` (meniul din tray **Set up full-screen streaming…** explică pașii și copiază comanda). Agentul (`orbit_stream_display.py`, rute HTTPS `GET /api/stream/display`, `POST /api/stream/display/fill`, `/modes`, `/second-screen`, `/revert`) adaugă rezoluțiile dispozitivelor în `vdd_settings.xml` (calea din `HKLM\SOFTWARE\MikeTheTech\VirtualDisplayDriver\VDDPATH`, altfel `C:\VirtualDisplayDriver`), păstrând mereu 1920×1080, 2560×1440, 3840×2160 și 60/120 Hz, apoi repornește driverul; dacă fișierul poate fi scris doar de administrator sau driverul trebuie repornit, Windows cere **o singură** confirmare UAC (Windows PowerShell din folderul de sistem dat de `GetSystemDirectoryW`). Agentul așteaptă răspunsul la prompt cel mult 60 de secunde (apoi răspunde 409); dacă promptul este aprobat mai târziu, scriptul de administrator nu mai face nimic, iar înainte să repornească driverul verifică din nou că nu rulează niciun stream și nicio aplicație în Sunshine. Căile și ID-urile ajung în script doar codate base64. Prin API-ul web al Sunshine (login-ul salvat) setează `output_name` (monitorul virtual, găsit în lista „Currently available display devices” din `GET /api/logs`), `dd_configuration_option`, `dd_resolution_option` și `dd_refresh_rate_option`; restul `sunshine.conf` rămâne neschimbat, configurația anterioară se păstrează în `%LOCALAPPDATA%\Orbit\settings.json` (`display.savedSunshineConfig`) și se pune înapoi la dezactivare. Sunshine este repornit doar când nimeni nu face stream și nicio aplicație nu rulează în Sunshine (verificat prin socket-urile procesului Sunshine și prin `GET http://127.0.0.1:<port>/serverinfo`, câmpul `currentgame`; altfel răspunsul este 409, iar dacă agentul nu poate verifica, tot 409). ID-ul monitorului virtual se ia doar dintr-o înregistrare a log-ului Sunshine și doar dacă are forma `{GUID}`. Al doilea ecran folosește `ensure_active` și mută monitorul virtual la stânga sau la dreapta monitorului principal.

## Biblioteca de jocuri

`orbit_library.py` (agent 4.7.0b1+, feature `library`) listează **toate jocurile instalate** pe PC, nu doar aplicațiile din Sunshine, citind numai fișiere locale și registrul (o sursă lipsă sau coruptă apare `available: false` și nu le ascunde pe celelalte):

- **Steam** (`steam:<appid>`): `libraryfolders.vdf` și `appmanifest_*.acf` din toate bibliotecile; mărimea, ultima jucare (`localconfig.vdf`), coperta portret locală din `appcache/librarycache` sau URL-ul public Steam. Pornire: `steam://rungameid/<id>`.
- **Epic Games** (`epic:<AppName>`): manifestele `.item` din ProgramData, fără DLC-uri, instalări parțiale sau Unreal Engine; coperta din cache-ul de catalog. Pornire: `com.epicgames.launcher://apps/…?action=launch`.
- **GOG** (`gog:<id>`): `HKLM\SOFTWARE\WOW6432Node\GOG.com\Games`, fără DLC-uri. Pornire: executabilul și argumentele din acea cheie.
- **Xbox / Microsoft Store** (`xbox:<PackageFamilyName>`): folderele aplicației Xbox numite de `.GamingRoot` de pe fiecare disc fix (implicit `XboxGames`) și pachetele înregistrate al căror folder are `MicrosoftGame.config`; logo-ul jocului ca imagine. Pornire: `shell:AppsFolder\<PFN>!<AppId>` prin explorer.exe.
- **EA app** (`ea:<offerID>`): manifestele `ProgramData\Origin\LocalContent\…\*.mfst` și cheile `EA Games` din registru, confirmate de `__Installer\installerdata.xml`. Pornire: `origin2://game/launch?offerIds=…`; un joc găsit doar în registru (fără offer ID) apare cu `canLaunch: false`.
- **Ubisoft Connect** (`ubisoft:<id>`): `HKLM\SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs\<id>`, titlul și mărimea din cheia de dezinstalare `Uplay Install <id>`. Pornire: `uplay://launch/<id>/0`.
- **Battle.net** (`battlenet:<uid>`): `ProgramData\Battle.net\Agent\product.db`. Pornire: `battlenet://<cod>` pentru produsele cunoscute (WoW, Diablo, Overwatch, StarCraft, Hearthstone, Call of Duty…); celelalte apar cu `canLaunch: false`.
- **Sunshine** (`sunshine:<hash al numelui>`): aplicațiile din `apps.json` care nu sunt deja unul dintre jocurile de mai sus, ca nimic din lista veche să nu dispară. Un joc potrivit cu o aplicație Sunshine are numele ei în `sunshineApp`.

API (tokenul principal, numai HTTPS):

- `GET /api/library`: lista din cache (rescanare automată după 10 minute): `{"scannedAt": "…Z", "sources": [{"source": "steam", "available": true, "count": 12}, …], "games": [{"id": "steam:570", "source": "steam", "title": "Dota 2", "sizeBytes": 41000000000, "lastPlayedAt": "…Z", "isRunning": true, "coverID": "<32 hex>", "coverURL": "https://…", "iconID": "<32 hex>", "sunshineApp": "Dota", "canLaunch": true}]}`. Jocurile care rulează sunt primele, apoi cele jucate recent, apoi alfabetic.
- `POST /api/library/rescan`: scanează din nou și întoarce lista nouă.
- `GET /api/library/cover/{coverID}`: imaginea (JPEG, PNG sau WebP, maximum 8 MB).
- `POST /api/library/launch` cu `{"id": "steam:570"}`: 202 `{"status": "launch_requested", "id", "title"}`. Acceptă numai ID-uri din scanarea curentă (404 altfel, 422 pentru un format greșit); URI-ul, AUMID-ul sau executabilul vin mereu din datele locale, niciodată de la client. 409 pentru un joc care nu se poate porni (descărcare neterminată, fără offer ID) sau în modul `--boot`, 503 când Windows refuză.

Listele nu conțin niciodată căi: copertele au ID-uri opace (HMAC al căii cu o cheie care există doar în procesul agentului), iar executabilele devin `iconID` pentru `GET /api/icons`. `/api/status` numește jocul din bibliotecă care rulează: `activeGame` primește titlul lui real, iar `activeGameID` ID-ul din bibliotecă (altfel `null`).

## Mod prezentare

Telecomanda de prezentare din Orbit controlează **PowerPoint pentru desktop** prin COM (`comtypes`, fără fișiere generate): cât rulează un slide show, comenzile ajung direct la PowerPoint, chiar dacă fereastra lui nu este în față, iar telefonul primește slide-ul curent, numărul de slide-uri, notițele vorbitorului, titlul și o miniatură PNG. Fără slide show (sau pentru Google Slides, Keynote pentru iCloud, un cititor PDF), agentul apasă taste în fereastra din față: →, ←, Home, End, F5, Shift+F5, Esc, B, W, iar pentru „mergi la slide-ul N” cifrele de pe tastatura numerică urmate de Enter. Pornirea slide show-ului trece prin COM doar când PowerPoint este fereastra din față; cu alt program în față (Google Slides, un PDF), F5 ajunge la acel program, chiar dacă în PowerPoint este deschisă o prezentare. Dacă în față este o fereastră PowerPoint care nu este slide show-ul sau Presenter View (editorul, un dialog) și nu rulează niciun slide show, agentul refuză tastele, în afară de F5/Shift+F5 (ar scrie în slide); decizia se ia după clasa ferestrei din față, deci funcționează și când PowerPoint nu este vizibil prin COM. PowerPoint se înregistrează pentru COM abia după ce fereastra lui pierde o dată focusul (comportament Office): dacă deschizi prezentarea și o pornești fără să comuți pe altă fereastră, telefonul nu vede notițele și miniaturile, iar comenzile merg prin taste, până la un Alt+Tab. PowerPoint pentru web nu este accesibil prin COM, deci folosește tastele. Un dialog deschis în PowerPoint blochează COM: agentul răspunde după câteva secunde cu un mesaj clar, fără să pună comenzile la coadă, iar o comandă pe care PowerPoint nu a început-o până atunci nu se mai aplică mai târziu. Dacă PowerPoint este blocat în fundal, în față este alt program și nu rula niciun slide show, agentul apasă tastele oricum.

API (tokenul principal, numai HTTPS, numai Windows): `GET /api/presentation` (starea; `source` spune dacă slide-ul și notițele vin din slide show sau din editor, iar `control` este `powerpoint`, `keys` sau `blocked`), `POST /api/presentation/{next|previous|first|last|start|startCurrent|end|black|white|goto}` cu JSON opțional `{"slide": N, "via": "auto|powerpoint|keys"}` (răspunsul spune în `via` dacă a folosit PowerPoint sau tastele), `GET /api/presentation/slide.png?slide=N&width=800`. Miniatura este exportată de PowerPoint într-un folder temporar privat, șters imediat după citire. Contractul complet este în docstring-ul din `orbit_presentation.py`.

## Webcam din iPhone

Telefonul poate fi folosit ca webcam de aplicațiile care folosesc camere DirectShow (Chrome, Edge, Teams, Discord, Zoom, OBS); aplicația Camera din Windows și aplicațiile din Store nu văd camera. Camera virtuală este [Softcam](https://github.com/tshino/softcam) (MIT), inclusă în `webcam/`, cu SHA-256 fixat în cod. Are nevoie de Microsoft Visual C++ 2015–2022 Redistributable 14.44 sau mai nou, x64 și x86 (`winget install Microsoft.VCRedist.2015+.x64` și `winget install Microsoft.VCRedist.2015+.x86`).

- `GET /api/webcam`: starea (instalată, înregistrată, camera activă, telefoane conectate, formatul și motivul când nu poate fi folosită).
- `POST /api/webcam/install`: o singură fereastră UAC copiază DLL-urile verificate în `%ProgramFiles%\Orbit\Webcam\<id>\` și le înregistrează cu `regsvr32` (64 și 32 de biți). Succesul este raportat numai după verificarea registrului.
- `POST /api/webcam/uninstall`: tot printr-o singură fereastră UAC, dezînregistrează camera (doar dacă indică fișierele Orbit) și șterge `%ProgramFiles%\Orbit\Webcam`. Dacă o aplicație deschisă (sau companionul, după ce telefonul a transmis imagine) mai folosește un fișier, răspunsul are `filesLeft: true`: repornește PC-ul și elimină webcamul din nou.
- `WS /ws/camera` (doar pe portul HTTPS, cu tokenul în antetul `Authorization`): un mesaj JSON cu formatul, apoi cadre JPEG.

Eliminare manuală (de exemplu după ce ai șters Orbit), într-un Command Prompt deschis ca administrator: `regsvr32 /u "%ProgramFiles%\Orbit\Webcam\<id>\softcam64.dll"`, apoi `%SystemRoot%\SysWOW64\regsvr32 /u "%ProgramFiles%\Orbit\Webcam\<id>\softcam32.dll"`, apoi șterge folderul `%ProgramFiles%\Orbit\Webcam`.

## DualSense în stream

Sunshine dă jocurilor un controller fără placă de sunet, așa că ele nu îi trimit haptic feedback. Cât rulează un stream, agentul conectează la PC un DualSense software (`orbit_virtual_dualsense.py`), pe care jocurile îl văd ca pe unul legat prin cablu, și îl leagă de controllerul conectat la telefon sau la Mac (`orbit_dualsense.py`, feature `dualsense`). Are nevoie de driverul [usbip-win2](https://github.com/vadimgrn/usbip-win2) 0.9.8.1 de Vadym Hrynchyshyn (BSD-2-Clause), care nu face parte din Orbit.

- `GET /api/dualsense`: starea driverului, motivul când nu poate fi folosit și un avertisment dacă pe PC este FACEIT.
- `POST /api/dualsense/install`: descarcă versiunea fixată de pe GitHub, îi verifică SHA-256 și o instalează printr-o singură fereastră UAC. Dispozitivele USB se opresc câteva secunde; uneori Windows cere o repornire.
- `POST /api/dualsense/uninstall`: rulează programul de dezinstalare al driverului, tot printr-o singură fereastră UAC.
- `WS /ws/dualsense` (doar pe portul HTTPS, cu tokenul în antetul `Authorization`): butoanele, stick-urile și mișcarea ajung la PC; efectele triggerelor, vibrațiile, lumina, haptic feedback-ul și sunetul boxei se întorc. Contractul complet este în docstring-ul din `orbit_dualsense.py`.

Serverul USB/IP ascultă doar pe `127.0.0.1`. După conectare, agentul pune la loc dispozitivele de sunet implicite, dacă Windows le mută pe controller. Eliminare manuală: **Settings → Apps → USBip**.

Proba pe un PC adevărat, din folderul repo-ului, cu Python-ul agentului: `python tools\check_dualsense_on_pc.py` conectează controllerul software cam 20 de secunde și verifică butoanele, efectele triggerelor, haptic feedback-ul și sunetul prin API-urile Windows pe care le folosesc jocurile.

## Costul curentului și rezumatul lunar

Agentul estimează energia consumată de PC și costul ei (funcția `energy`) și ține evidența jocurilor pentru rezumatul lunar (`summary`). În aplicație (Orbit Pro): **Tools → Electricity Cost** și **Tools → Monthly Summary** pe iPhone și iPad, cardul **This Month** din **Sessions** pe Mac. Pe PC, meniul din tray **Electricity price...** arată țara, prețul și sursa lui.

- **Estimarea:** la fiecare citire a telemetriei, agentul adaugă timpul scurs (cel mult 5 secunde pe citire, deci somnul PC-ului și blocajele nu se numără) la ziua curentă și la jocul care rulează, cu puterea de la priză `(W CPU + W GPU + restul PC-ului) / randamentul sursei`. Restul PC-ului este implicit **60 W** (0–500 W), randamentul **88 %** (50–100 %), ambele reglabile din aplicație. O citire CPU/GPU lipsă contează 0 W, iar acel timp iese din acoperire (`coverage`, partea din timp cu senzori). Fiecare interval folosește prețul valabil atunci. Nu sunt incluse monitoarele, alte dispozitive, timpul în care PC-ul doarme sau e oprit și cel în care agentul nu rulează, deci factura reală e mai mare.
- **Prețul pe kWh**, în această ordine: prețul tău, setat din aplicație; prețul mediu pentru gospodării, cu toate taxele, publicat de Eurostat pentru țara PC-ului (setul `nrg_pc_204`, în moneda națională), descărcat de la `ec.europa.eu` cel mult o dată la 30 de zile, printr-o cerere care nu conține nimic despre tine sau PC (`ORBIT_ENERGY_PRICE_REFRESH=0` oprește descărcarea); tabelul inclus în agent (Eurostat 2026-S1 pentru UE, SEE și țările candidate, plus SUA, Marea Britanie și Elveția); altfel, aplicația îți cere prețul. Țara vine din setarea Windows **Country or region**, fără permisiune de localizare. Un preț nou contează de acum înainte: zilele deja înregistrate își păstrează prețul, iar o altă monedă afișează tot istoricul la noul preț (sumele în monede diferite nu se adună niciodată).
- **Rezumatul lunar:** cât timp rulează un joc, agentul adună pe zi și pe joc timpul de joc, FPS-ul și temperaturile CPU/GPU (medii și maxime). O sesiune se încheie abia după ce jocul lipsește 5 minute, deci o repornire rapidă rămâne aceeași sesiune; sesiunile și zilele cu mai puțin de un minut de joc nu se numără. Numele jocurilor vin din manifestele Steam (`appmanifest_*.acf`) și Epic (`.item`), altfel din numele executabilului; `ORBIT_STEAM_PATH`, `ORBIT_STEAM_LIBRARIES` și `ORBIT_EPIC_MANIFESTS` schimbă locurile căutate. În prima zi a lunii (sau la prima pornire a agentului în primele 7 zile), agentul anunță o singură dată rezumatul lunii trecute, cu evenimentul `summary.ready`, dacă luna are cel puțin un minut de joc. Anunțul se oprește din aplicație (**Notifications → My monthly summary is ready**) sau cu `alerts.summary.enabled: false`.
- **Ce rămâne pe PC:** `%LOCALAPPDATA%\Orbit\ledger.sqlite3`, pe zi și pe joc (energie, cost și monedă, timp de joc, FPS, temperaturi, începutul și sfârșitul sesiunilor), păstrat **400 de zile** și scris la fiecare 60 de secunde și la oprire; prețul tău și setările estimării în `settings.json` (secțiunea `energy`); tabelul Eurostat în `energy-prices.json`. Nu conține fișiere, clipboard sau tokenuri.

API (tokenul principal, numai HTTPS): `GET /api/energy/price` (țara, `pricePerKWh`, `currency`, sursa, perioada, `isOverride`, media publicată), `PUT /api/energy/price` cu `{"pricePerKWh": 1.07, "currency": "RON"}` (0–100.000, cod de monedă din trei litere) sau `{"reset": true}`, `GET/PUT /api/energy/settings` cu `{"baseWatts": 60, "psuEfficiency": 0.88}`, `GET /api/energy/summary?month=YYYY-MM` (implicit luna curentă: kWh, cost, zilele, jocurile, astăzi, împărțirea CPU/GPU/restul PC-ului/pierderi, orele urmărite, lunile disponibile) și `GET /api/summary?month=YYYY-MM` (timp de joc, zile, sesiuni, jocul de top, fiecare joc cu FPS mediu și temperatura maximă a GPU-ului, cea mai lungă sesiune, ziua cea mai plină, temperaturile maxime, energia, luna trecută). `GET /api/history/sessions/{id}` include și `energy` (`kWh`, `cost`, `currency`, `coverage`). O valoare greșită primește 422 cu motivul, iar 503 înseamnă că evidența nu rulează încă. Costurile sunt rotunjite la două zecimale. Contractul complet este în docstring-urile din `orbit_energy.py` și `orbit_summary.py`.

## Pornire înainte de autentificarea în Windows

Din meniul pictogramei din tray, **Start before Windows sign-in (boot task)** creează (cu drepturi de administrator, prin UAC) un task programat care pornește companionul la boot, în contul tău, fără parolă salvată (tip de logon S4U, deci aceleași fișiere `%LOCALAPPDATA%\Orbit`, aceeași identitate TLS). Instanța de boot rulează cu `--boot`: fără pictogramă în tray, iar funcțiile care au nevoie de desktop (mouse, tastatură, previzualizare, clipboard) nu sunt disponibile până te autentifici. Când te autentifici, instanța normală din tray pornește, îi cere celei de boot să se oprească (`POST /api/internal/handover`, doar de pe loopback, cu token) și preia porturile. Astfel telefonul se poate conecta imediat după pornirea PC-ului (stare, Wake-on-LAN, fișiere, stream prin Sunshine, care rulează oricum ca serviciu). Dacă task-ul nu pornește (contul nu are dreptul „Log on as a batch job”), rulează manual, ca administrator: `schtasks /Create /F /SC ONSTART /RU SYSTEM /RL HIGHEST /TN "Orbit PC Companion (boot)" /TR "\"<cale>\pythonw.exe\" \"<cale>\orbit_agent.py\" --boot"`; în acest caz instanța de boot folosește identitatea TLS a contului SYSTEM, deci telefonul trebuie asociat o dată și cu ea.

`/api/status` raportează `sessionLocked`: `true` cât timp Windows afișează ecranul de autentificare sau de blocare (procesul LogonUI), `false` când sesiunea este deschisă, `null` în afara Windows. Aplicațiile arată „Locked” în locul lui „Online”.

## Configurare avansată

Variabilele de mediu trebuie setate înainte de pornirea agentului:

| Variabilă | Rol |
| --- | --- |
| `ORBIT_API_TOKEN` | Token propriu de minimum 24 de caractere; înlocuiește tokenul din fișier |
| `ORBIT_TOKEN_FILE` | Altă locație pentru fișierul tokenului |
| `ORBIT_HOST` | Adresa de ascultare, implicit `0.0.0.0` pentru acces LAN |
| `ORBIT_PORT` | Portul HTTP (doar descoperire și asociere din 4.7), implicit `8765` |
| `ORBIT_TLS_PORT` | Portul HTTPS/WSS, implicit `8766`; trebuie să difere de portul HTTP |
| `ORBIT_HISTORY_FILE` | Altă locație pentru baza SQLite a istoricului; implicit `%LOCALAPPDATA%\Orbit\history.sqlite3` |
| `ORBIT_PRESENTMON_CSV` | Calea completă a CSV-ului PresentMon activ; numele recomandat |
| `ORBIT_PRESENTATION_CSV` | Alias de compatibilitate, folosit numai dacă `ORBIT_PRESENTMON_CSV` lipsește |
| `ORBIT_LHM_URL` | Endpoint HTTP local LibreHardwareMonitor; implicit `http://127.0.0.1:8085/data.json` |
| `ORBIT_NETWORK_INTERFACE` | Numele exact al adaptorului de trafic; implicit selecție automată |
| `ORBIT_GAME_PROCESSES` | Executabilele de jocuri suplimentare, separate prin `;` |
| `ORBIT_NOT_GAME_PROCESSES` | Executabile care nu sunt jocuri, separate prin `;` (pe lângă lista inclusă: Wallpaper Engine, SteamVR…) |
| `ORBIT_SUNSHINE_APPS` | Calea explicită spre Sunshine `apps.json` |
| `ORBIT_SUNSHINE_CONF` | Calea explicită spre `sunshine.conf` (porturi, nume) |
| `ORBIT_SUNSHINE_LOGIN_FILE` | Altă locație pentru login-ul web UI Sunshine salvat (`.orbit-sunshine-login`) |
| `ORBIT_ENERGY_PRICE_REFRESH` | `0` oprește descărcarea tabelului de prețuri Eurostat; rămân prețul tău, ultimul tabel descărcat și tabelul inclus în agent |

API-ul de status include `agentVersion`, `sensorSource`, `sensorStatus`, `gpuSource` și `networkInterface`, păstrează câmpurile istorice și include `fps`, `fpsSource`, `fpsUnavailableReason`, `activeGameProcess`, `activeGameID`, `lastUpdated`, `volumeAvailable` și `telemetryAvailable`. Metricile extinse includ `cpuPowerWatts`, `gpuPowerWatts`, `vramUsedGB`, `vramTotalGB`, `cpuClockMHz`, `cpuClockSource`, `cpuFanRPM`, `gpuFanPercent`, `networkUploadMBps`, `networkDownloadMBps`, `diskReadMBps` și `diskWriteMBps`. Senzorii necunoscuți sunt `null`; clienții trebuie să respecte indicatorii de disponibilitate pentru câmpurile numerice păstrate pentru compatibilitate. `/api/specs` oferă inventarul structurat separat de măsurătorile live.

## Verificări pentru dezvoltare

```powershell
.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.venv\Scripts\python.exe -m unittest discover -p "test_*.py" -v
```

Testele folosesc fișiere temporare și adaptoare Windows simulate; nu trimit comenzi PC reale. Verifică autentificarea și separarea tokenurilor, cerința HTTPS pentru noile funcții, identitatea TLS persistentă, accesul și mutările fișierelor, transferurile întrerupte și coliziunile, clipboardul Unicode, sesiunile audio/cleanup COM, retenția/golurile/reluarea istoricului și regresiile de monitorizare, FPS, Task Manager și volum. Comenzile native, transferurile pe volume Windows reale, Recycle Bin, mixerul, senzorii și FPS-ul trebuie validate separat pe un PC Windows real. Buildul iOS și compatibilitatea JSON se verifică prin comenzile din [README-ul principal](../README.md#verificări-de-dezvoltare).
