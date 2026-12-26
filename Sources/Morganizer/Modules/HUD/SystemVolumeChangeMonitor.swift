import AudioToolbox
import CoreAudio
import Foundation

protocol VolumeChangeMonitoring: AnyObject {
    func start(handler: @escaping () -> Void)
    func stop()
}

protocol AudioPropertyListening: AnyObject {
    func addPropertyListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue,
        listener: @escaping AudioObjectPropertyListenerBlock
    ) -> OSStatus

    func removePropertyListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue,
        listener: @escaping AudioObjectPropertyListenerBlock
    ) -> OSStatus
}

protocol VolumeDeviceInspecting {
    func defaultOutputDeviceID() -> AudioDeviceID?
    func listenAddresses(for deviceID: AudioDeviceID) -> [AudioObjectPropertyAddress]
}

final class CoreAudioPropertyListener: AudioPropertyListening {
    func addPropertyListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue,
        listener: @escaping AudioObjectPropertyListenerBlock
    ) -> OSStatus {
        var mutable = address
        return AudioObjectAddPropertyListenerBlock(objectID, &mutable, queue, listener)
    }

    func removePropertyListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue,
        listener: @escaping AudioObjectPropertyListenerBlock
    ) -> OSStatus {
        var mutable = address
        return AudioObjectRemovePropertyListenerBlock(objectID, &mutable, queue, listener)
    }
}

struct SystemVolumeDeviceInspector: VolumeDeviceInspecting {
    private let controller: SystemVolumeController

    init(controller: SystemVolumeController = SystemVolumeController()) {
        self.controller = controller
    }

    func defaultOutputDeviceID() -> AudioDeviceID? {
        controller.defaultOutputDeviceID()
    }

    func listenAddresses(for deviceID: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        var addresses: [AudioObjectPropertyAddress] = []
        if controller.hasVirtualMainVolume(deviceID: deviceID) {
            addresses.append(
                AudioObjectPropertyAddress(
                    mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: kAudioObjectPropertyElementMain
                )
            )
        }
        for channel in controller.resolvedOutputVolumeChannels(deviceID: deviceID) {
            addresses.append(
                AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyVolumeScalar,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: channel
                )
            )
        }
        for channel in controller.resolvedOutputMuteChannels(deviceID: deviceID) {
            addresses.append(
                AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyMute,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: channel
                )
            )
        }
        return addresses
    }
}

/// Subscribes to default-output, volume, and mute changes so the HUD can refresh without polling.
final class SystemVolumeChangeMonitor: VolumeChangeMonitoring {
    private let listener: any AudioPropertyListening
    private let devices: any VolumeDeviceInspecting
    private let queue: DispatchQueue
    private var handler: (() -> Void)?
    private var isRunning = false
    private var attachedDeviceID: AudioDeviceID?
    private var deviceRegistrations: [AudioObjectPropertyAddress] = []
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var deviceListener: AudioObjectPropertyListenerBlock?

    static let defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    init(
        listener: any AudioPropertyListening = CoreAudioPropertyListener(),
        devices: any VolumeDeviceInspecting = SystemVolumeDeviceInspector(),
        queue: DispatchQueue = .main
    ) {
        self.listener = listener
        self.devices = devices
        self.queue = queue
    }

    deinit {
        stop()
    }

    var currentDeviceID: AudioDeviceID? { attachedDeviceID }

    func start(handler: @escaping () -> Void) {
        stop()
        self.handler = handler
        isRunning = true
        let defaultListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handleDefaultDeviceChange()
        }
        let propertyListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handler?()
        }
        defaultDeviceListener = defaultListener
        deviceListener = propertyListener
        _ = listener.addPropertyListener(
            objectID: AudioObjectID(kAudioObjectSystemObject),
            address: Self.defaultOutputAddress,
            queue: queue,
            listener: defaultListener
        )
        attachCurrentDevice()
    }

    func stop() {
        detachCurrentDevice()
        if let defaultDeviceListener {
            _ = listener.removePropertyListener(
                objectID: AudioObjectID(kAudioObjectSystemObject),
                address: Self.defaultOutputAddress,
                queue: queue,
                listener: defaultDeviceListener
            )
        }
        defaultDeviceListener = nil
        deviceListener = nil
        handler = nil
        isRunning = false
    }

    private func handleDefaultDeviceChange() {
        guard isRunning else { return }
        let nextID = devices.defaultOutputDeviceID()
        if nextID != attachedDeviceID {
            detachCurrentDevice()
            attachCurrentDevice()
        }
        handler?()
    }

    private func attachCurrentDevice() {
        guard let deviceListener, let deviceID = devices.defaultOutputDeviceID() else {
            attachedDeviceID = nil
            deviceRegistrations = []
            return
        }
        attachedDeviceID = deviceID
        var registered: [AudioObjectPropertyAddress] = []
        for address in devices.listenAddresses(for: deviceID) {
            let status = listener.addPropertyListener(
                objectID: deviceID,
                address: address,
                queue: queue,
                listener: deviceListener
            )
            if status == noErr {
                registered.append(address)
            }
        }
        deviceRegistrations = registered
    }

    private func detachCurrentDevice() {
        guard let deviceListener, let deviceID = attachedDeviceID else {
            attachedDeviceID = nil
            deviceRegistrations = []
            return
        }
        for address in deviceRegistrations {
            _ = listener.removePropertyListener(
                objectID: deviceID,
                address: address,
                queue: queue,
                listener: deviceListener
            )
        }
        attachedDeviceID = nil
        deviceRegistrations = []
    }
}
