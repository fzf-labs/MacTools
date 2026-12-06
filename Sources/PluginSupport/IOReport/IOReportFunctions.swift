import Darwin
import Foundation

final class IOReportFunctions {
    typealias CopyChannelsInGroup = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    typealias CreateSubscription = @convention(c) (
        UnsafeMutableRawPointer?,
        CFMutableDictionary?,
        UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?,
        UInt64,
        CFTypeRef?
    ) -> OpaquePointer?
    typealias CreateSamples = @convention(c) (OpaquePointer?, CFMutableDictionary?, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias ChannelString = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    typealias SimpleGetIntegerValue = @convention(c) (CFDictionary, Int32) -> Int64

    let handle: UnsafeMutableRawPointer
    let copyChannelsInGroup: CopyChannelsInGroup
    let createSubscription: CreateSubscription
    let createSamples: CreateSamples
    let channelGetGroup: ChannelString
    let channelGetChannelName: ChannelString
    let channelGetUnitLabel: ChannelString
    let simpleGetIntegerValue: SimpleGetIntegerValue
    private static var channelArrayKey: CFString { "IOReportChannels" as CFString }

    init?() {
        guard let handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY) else { return nil }
        guard
            let copyChannelsInGroup = Self.loadFunction(
                named: "IOReportCopyChannelsInGroup",
                from: handle,
                as: CopyChannelsInGroup.self
            ),
            let createSubscription = Self.loadFunction(
                named: "IOReportCreateSubscription",
                from: handle,
                as: CreateSubscription.self
            ),
            let createSamples = Self.loadFunction(
                named: "IOReportCreateSamples",
                from: handle,
                as: CreateSamples.self
            ),
            let channelGetGroup = Self.loadFunction(
                named: "IOReportChannelGetGroup",
                from: handle,
                as: ChannelString.self
            ),
            let channelGetChannelName = Self.loadFunction(
                named: "IOReportChannelGetChannelName",
                from: handle,
                as: ChannelString.self
            ),
            let channelGetUnitLabel = Self.loadFunction(
                named: "IOReportChannelGetUnitLabel",
                from: handle,
                as: ChannelString.self
            ),
            let simpleGetIntegerValue = Self.loadFunction(
                named: "IOReportSimpleGetIntegerValue",
                from: handle,
                as: SimpleGetIntegerValue.self
            )
        else {
            dlclose(handle)
            return nil
        }

        self.handle = handle
        self.copyChannelsInGroup = copyChannelsInGroup
        self.createSubscription = createSubscription
        self.createSamples = createSamples
        self.channelGetGroup = channelGetGroup
        self.channelGetChannelName = channelGetChannelName
        self.channelGetUnitLabel = channelGetUnitLabel
        self.simpleGetIntegerValue = simpleGetIntegerValue
    }

    deinit {
        dlclose(handle)
    }

    func energyChannels(matching includes: (String) -> Bool) -> CFMutableDictionary? {
        guard let source = copyChannelsInGroup("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let result = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, source) else {
            return nil
        }
        var callbacks = kCFTypeArrayCallBacks
        guard let selected = CFArrayCreateMutable(kCFAllocatorDefault, 0, &callbacks) else { return result }
        Self.visitChannels(in: source) { item in
            guard let name = channelGetChannelName(item)?.takeUnretainedValue() as String?, includes(name) else { return }
            CFArrayAppendValue(selected, Unmanaged.passUnretained(item).toOpaque())
        }
        if CFArrayGetCount(selected) > 0 {
            let key = Self.channelArrayKey
            withExtendedLifetime(key) {
                CFDictionarySetValue(result, Unmanaged.passUnretained(key).toOpaque(), Unmanaged.passUnretained(selected).toOpaque())
            }
        }
        return result
    }

    @discardableResult
    static func visitChannels(in dictionary: CFDictionary, _ visit: (CFDictionary) -> Void) -> Bool {
        let key = channelArrayKey
        guard let rawArray = withExtendedLifetime(key, {
            CFDictionaryGetValue(dictionary, Unmanaged.passUnretained(key).toOpaque())
        }) else {
            return false
        }
        let array = Unmanaged<CFTypeRef>.fromOpaque(rawArray).takeUnretainedValue()
        guard CFGetTypeID(array) == CFArrayGetTypeID() else { return false }
        let channels = unsafeDowncast(array, to: CFArray.self)
        for offset in 0..<CFArrayGetCount(channels) {
            guard let rawItem = CFArrayGetValueAtIndex(channels, offset) else { continue }
            let item = Unmanaged<CFTypeRef>.fromOpaque(rawItem).takeUnretainedValue()
            guard CFGetTypeID(item) == CFDictionaryGetTypeID() else { continue }
            visit(unsafeDowncast(item, to: CFDictionary.self))
        }
        return true
    }

    private static func loadFunction<T>(named name: String, from handle: UnsafeMutableRawPointer, as type: T.Type) -> T? {
        guard let symbol = dlsym(handle, name) else {
            return nil
        }

        return unsafeBitCast(symbol, to: type)
    }
}
