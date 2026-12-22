#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Swift cannot define C variadic functions, so this tiny bridge formats the library's
// log messages and forwards them to a plain callback.
typedef void (*OrbitMoonlightLogSink)(const char* message);
void OrbitMoonlightSetLogSink(OrbitMoonlightLogSink sink);
void OrbitMoonlightLogMessage(const char* format, ...);

#ifdef __cplusplus
}
#endif

#include "Limelight.h"

#ifdef __cplusplus
extern "C" {
#endif
// Points the library's variadic log callback at the bridge above.
void OrbitMoonlightInstallLogCallback(PCONNECTION_LISTENER_CALLBACKS callbacks);

// DualSense audio extension (OrbitControllerAudio.c).
#define ORBIT_PACKET_CONTROLLER_HAPTICS 0x5601
#define ORBIT_PACKET_CONTROLLER_SPEAKER 0x5602
// Session feature flags (`x-ml-general.featureFlags`).
#define ORBIT_FF_CONTROLLER_HAPTICS 0x04
#define ORBIT_FF_CONTROLLER_SPEAKER 0x08
// Controller capabilities in the arrival event; the speaker one only means that for LI_CTYPE_PS.
#define ORBIT_CCAP_CONTROLLER_HAPTICS 0x8000
#define ORBIT_CCAP_CONTROLLER_SPEAKER 0x4000

// Called on the control stream's receive thread: copy what is needed and return at once.
typedef void (*OrbitControllerAudioHandler)(uint16_t packetType, const uint8_t* payload, int length);
// Set before LiStartConnection(): the flags are part of the session setup. NULL turns the extension off.
void OrbitSetControllerAudioHandler(OrbitControllerAudioHandler handler, uint32_t featureFlags);
uint32_t OrbitControllerAudioFeatureFlags(void);
// True when the packet belongs to the extension (handled or not).
bool OrbitHandleControllerAudioPacket(uint16_t type, const uint8_t* payload, int length);
// Names the owner of a controller's speaker data (nonzero, new for every allocation). Must be sent right before
// that controller's LiSendControllerArrivalEvent().
int OrbitSendControllerSpeakerBinding(uint8_t controllerNumber, uint64_t owner);
#ifdef __cplusplus
}
#endif
