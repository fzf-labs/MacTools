import Foundation
import ObjectiveC

@MainActor
final class CoreBrightnessTrueToneClient {
    private typealias BoolIMP = @convention(c) (AnyObject, Selector) -> Bool
    private typealias SetBoolIMP = @convention(c) (AnyObject, Selector, Bool) -> Void

    private let adaptationClient: NSObject?
    private let supportedSel = NSSelectorFromString("supported")
    private let getEnabledSel = NSSelectorFromString("getEnabled")
    private let setEnabledSel = NSSelectorFromString("setEnabled:")

    init() {
        let bundle = Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")
        _ = bundle?.load()
        guard let cls = NSClassFromString("CBAdaptationClient") as? NSObject.Type else {
            adaptationClient = nil
            return
        }
        adaptationClient = cls.init()
    }

    var isSupported: Bool {
        guard let obj = adaptationClient,
              obj.responds(to: supportedSel),
              let imp = class_getMethodImplementation(type(of: obj), supportedSel) else {
            return false
        }
        return unsafeBitCast(imp, to: BoolIMP.self)(obj, supportedSel)
    }

    var isEnabled: Bool? {
        guard let obj = adaptationClient,
              obj.responds(to: getEnabledSel),
              let imp = class_getMethodImplementation(type(of: obj), getEnabledSel) else {
            return nil
        }
        return unsafeBitCast(imp, to: BoolIMP.self)(obj, getEnabledSel)
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        guard let obj = adaptationClient,
              obj.responds(to: setEnabledSel),
              let imp = class_getMethodImplementation(type(of: obj), setEnabledSel) else {
            return false
        }
        unsafeBitCast(imp, to: SetBoolIMP.self)(obj, setEnabledSel, enabled)
        return isEnabled == enabled
    }
}
