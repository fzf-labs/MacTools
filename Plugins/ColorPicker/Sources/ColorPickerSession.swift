import AppKit
import Foundation
import MacToolsPluginKit

struct ColorPickerStore: Equatable, Codable {
    static let storageKey = "state"
    static let historyLimit = 16

    var copyOnPick = true
    var format: ColorFormat = .hex
    var uppercaseHex = true
    var history: [ColorSample] = []
    var current: ColorSample?

    mutating func remember(_ sample: ColorSample) {
        let color = sample.quantized()
        current = color
        history.removeAll { $0.identity == color.identity }
        history.insert(color, at: 0)
        if history.count > Self.historyLimit {
            history.removeLast(history.count - Self.historyLimit)
        }
    }

    @MainActor
    static func load(from storage: PluginStorage) -> ColorPickerStore {
        guard let data = storage.data(forKey: storageKey),
              let store = try? JSONDecoder().decode(ColorPickerStore.self, from: data) else {
            return ColorPickerStore()
        }
        var bounded = store
        if bounded.history.count > historyLimit {
            bounded.history = Array(bounded.history.prefix(historyLimit))
        }
        return bounded
    }

    @MainActor
    func save(to storage: PluginStorage) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        storage.set(data, forKey: Self.storageKey)
    }
}

@MainActor
protocol ScreenColorSampling: AnyObject {
    func sampleColor() async -> ColorSample?
}

@MainActor
protocol ColorTextCopying: AnyObject {
    func copy(_ text: String)
}

@MainActor
final class SystemScreenColorSampler: ScreenColorSampling {
    private var sampler: NSColorSampler?

    func sampleColor() async -> ColorSample? {
        await withCheckedContinuation { continuation in
            let sampler = NSColorSampler()
            self.sampler = sampler
            NSApp.activate(ignoringOtherApps: true)
            sampler.show { [weak self] color in
                let sample = Self.makeSample(from: color)
                Task { @MainActor in
                    self?.sampler = nil
                    continuation.resume(returning: sample)
                }
            }
        }
    }

    nonisolated private static func makeSample(from color: NSColor?) -> ColorSample? {
        guard let rgb = color?.usingColorSpace(.sRGB) else { return nil }
        return ColorSample(
            red: rgb.redComponent,
            green: rgb.greenComponent,
            blue: rgb.blueComponent,
            alpha: rgb.alphaComponent
        )?.quantized()
    }
}

@MainActor
final class PasteboardColorTextCopying: ColorTextCopying {
    func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

@MainActor
final class ColorPickerSession: ObservableObject {
    @Published private(set) var store: ColorPickerStore
    @Published private(set) var isSampling = false
    @Published private(set) var copiedFormat: ColorFormat?
    @Published private(set) var localeRevision = 0

    var onChange: (() -> Void)?

    private let storage: PluginStorage
    private let sampler: any ScreenColorSampling
    private let copier: any ColorTextCopying
    private var pickGeneration = 0

    init(
        storage: PluginStorage,
        sampler: any ScreenColorSampling = SystemScreenColorSampler(),
        copier: any ColorTextCopying = PasteboardColorTextCopying()
    ) {
        self.storage = storage
        self.sampler = sampler
        self.copier = copier
        let loaded = ColorPickerStore.load(from: storage)
        store = loaded
    }

    var current: ColorSample? { store.current }
    var history: [ColorSample] { store.history }

    func pick() async -> Bool {
        guard !isSampling else { return false }
        isSampling = true
        pickGeneration += 1
        let generation = pickGeneration
        onChange?()
        let sample = await sampler.sampleColor()
        guard generation == pickGeneration else { return false }
        isSampling = false
        guard let sample else {
            onChange?()
            return false
        }
        accept(sample, copy: store.copyOnPick)
        return true
    }

    func cancelPick() {
        guard isSampling else { return }
        pickGeneration += 1
        isSampling = false
        onChange?()
    }

    func select(_ sample: ColorSample) {
        accept(sample, copy: false)
    }

    func copy(_ format: ColorFormat) {
        guard let current = store.current else { return }
        copier.copy(ColorTextCodec.string(
            for: current,
            format: format,
            uppercaseHex: store.uppercaseHex
        ))
        copiedFormat = format
        onChange?()
    }

    func setCopyOnPick(_ enabled: Bool) {
        store.copyOnPick = enabled
        publish()
    }

    func setFormat(_ format: ColorFormat) {
        store.format = format
        publish()
    }

    func setUppercaseHex(_ enabled: Bool) {
        store.uppercaseHex = enabled
        publish()
    }

    func clearHistory() {
        store.history = []
        publish()
    }

    func noteLocaleChange() {
        localeRevision &+= 1
    }

    private func accept(_ sample: ColorSample, copy shouldCopy: Bool) {
        store.remember(sample)
        guard let current = store.current else { return }
        copiedFormat = nil
        store.save(to: storage)
        if shouldCopy {
            copier.copy(ColorTextCodec.string(
                for: current,
                format: store.format,
                uppercaseHex: store.uppercaseHex
            ))
            copiedFormat = store.format
        }
        onChange?()
    }

    private func publish() {
        store.save(to: storage)
        onChange?()
    }
}
