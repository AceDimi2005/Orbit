// Orbit's client side of the DualSense audio extension some Sunshine forks speak (Vibepollo): waveform haptics
// (control packet 0x5601) and the controller's speaker (0x5602). The packets are parsed in Swift
// (ControllerAudio.swift); this file only connects them to the library. A host without the extension never sends
// them, and ignores the two feature flags, the two capability bits and the binding packet.
#include "Limelight-internal.h"
#include "OrbitMoonlightBridge.h"

static OrbitControllerAudioHandler gHandler = NULL;
static uint32_t gFeatureFlags = 0;

void OrbitSetControllerAudioHandler(OrbitControllerAudioHandler handler, uint32_t featureFlags) {
    gHandler = handler;
    gFeatureFlags = handler != NULL ? featureFlags : 0;
}

uint32_t OrbitControllerAudioFeatureFlags(void) {
    return gFeatureFlags;
}

bool OrbitHandleControllerAudioPacket(uint16_t type, const uint8_t* payload, int length) {
    if (type != ORBIT_PACKET_CONTROLLER_HAPTICS && type != ORBIT_PACKET_CONTROLLER_SPEAKER) {
        return false;
    }
    OrbitControllerAudioHandler handler = gHandler;
    if (handler != NULL && payload != NULL && length > 0) {
        handler(type, payload, length);
    }
    return true;
}
