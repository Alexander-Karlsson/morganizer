import AudioToolbox
import CoreAudio
import Foundation

protocol AudioOutputDeviceListMonitoring: AnyObject {
    func start(handler: @escaping () -> Void)
    func stop()
}

protocol AudioHardwarePropertyListening: AnyObject {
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

final class CoreAudioHardwarePropertyListener: AudioHardwarePropertyListening {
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

/// Notifies when the hardware output device list or default output changes.
final class CoreAudioOutputDeviceListMonitor: AudioOutputDeviceListMonitoring {
    static let devicesAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    static let defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    private let listener: any AudioHardwarePropertyListening
    private let queue: DispatchQueue
    private var handler: (() -> Void)?
    private var devicesListener: AudioObjectPropertyListenerBlock?
    private var defaultOutputListener: AudioObjectPropertyListenerBlock?

    init(
        listener: any AudioHardwarePropertyListening = CoreAudioHardwarePropertyListener(),
        queue: DispatchQueue = .main
    ) {
        self.listener = listener
        self.queue = queue
    }

    deinit {
        stop()
    }

    func start(handler: @escaping () -> Void) {
        stop()
        self.handler = handler
        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handler?()
        }
        let defaultBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handler?()
        }
        devicesListener = devicesBlock
        defaultOutputListener = defaultBlock
        _ = listener.addPropertyListener(
            objectID: AudioObjectID(kAudioObjectSystemObject),
            address: Self.devicesAddress,
            queue: queue,
            listener: devicesBlock
        )
        _ = listener.addPropertyListener(
            objectID: AudioObjectID(kAudioObjectSystemObject),
            address: Self.defaultOutputAddress,
            queue: queue,
            listener: defaultBlock
        )
    }

    func stop() {
        if let devicesListener {
            _ = listener.removePropertyListener(
                objectID: AudioObjectID(kAudioObjectSystemObject),
                address: Self.devicesAddress,
                queue: queue,
                listener: devicesListener
            )
        }
        if let defaultOutputListener {
            _ = listener.removePropertyListener(
                objectID: AudioObjectID(kAudioObjectSystemObject),
                address: Self.defaultOutputAddress,
                queue: queue,
                listener: defaultOutputListener
            )
        }
        devicesListener = nil
        defaultOutputListener = nil
        handler = nil
    }
}
