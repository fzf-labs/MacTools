import AppKit
import MacToolsPluginKit
import SwiftUI

struct ImageBatchInspector: View {
    @ObservedObject var session: ImageBatchSession
    let chooseWatermarkImage: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            controls
        }
        .font(PluginTypography.control.font)
    }

    @ViewBuilder
    private var controls: some View {
        switch session.selectedOperation {
        case .compress:
            VStack(alignment: .leading, spacing: 6) {
                slider("压缩质量", value: $session.parameters.compressQuality, in: 1...100,
                       display: "\(Int(session.parameters.compressQuality))%")
                note("适用于 JPEG、HEIC 等有损格式。")
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("大小上限") {
                    HStack(spacing: 5) {
                        TextField("不限", value: $session.parameters.compressTargetKB, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 66)
                            .accessibilityLabel("大小上限")
                        Text("KB").foregroundStyle(.secondary)
                    }
                }
                note("设置上限后，无损图片将以 JPEG 导出。")
            }

        case .convert:
            formatPicker($session.parameters.convertFormat)
            note("转换为 JPEG 或 BMP 时，透明区域填充为白色。")

        case .resize:
            Picker("缩放模式", selection: $session.parameters.resizeMode) {
                ForEach(ResizeMode.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if session.parameters.resizeMode == .percentage {
                slider("缩放比例", value: $session.parameters.resizePercentage, in: 5...500, step: 5,
                       display: "\(Int(session.parameters.resizePercentage))%")
            } else {
                HStack(spacing: 10) {
                    dimension("宽度（px）", value: $session.parameters.resizeWidth)
                    dimension("高度（px）", value: $session.parameters.resizeHeight)
                }
                Toggle("保持宽高比", isOn: $session.parameters.resizePreserveAspect)
                    .toggleStyle(.switch)
                if session.parameters.resizePreserveAspect {
                    note("图片会缩放至指定范围内。宽或高可设为 0，由另一边计算。")
                }
            }

        case .watermark:
            watermarkControls

        case .roundedCorners:
            slider("圆角半径", value: $session.parameters.roundedCornerRadiusPercentage, in: 1...50,
                   display: "\(Int(session.parameters.roundedCornerRadiusPercentage))%")
            note("按短边计算圆角，以 PNG 导出并保留透明区域。")

        case .padding:
            paddingControls

        case .crop:
            Picker("裁剪比例", selection: $session.parameters.cropRatio) {
                ForEach(CropRatio.allCases) { Text($0.rawValue).tag($0) }
            }
            if session.parameters.cropRatio == .custom {
                HStack(spacing: 10) {
                    ratioField("宽度比例", value: $session.parameters.cropCustomWidth)
                    Text("∶").foregroundStyle(.secondary)
                    ratioField("高度比例", value: $session.parameters.cropCustomHeight)
                }
            }
            note("以图片中心为基准裁剪。")

        case .rotate:
            Picker("旋转角度", selection: $session.parameters.rotatePreset) {
                ForEach(RotateAnglePreset.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if session.parameters.rotatePreset == .custom {
                slider("角度", value: $session.parameters.rotateCustomDegrees, in: -180...180,
                       display: "\(Int(session.parameters.rotateCustomDegrees))°")
            }
            note("正角度为顺时针。以 PNG 导出并保留透明边缘。")

        case .flip:
            Picker("翻转方向", selection: $session.parameters.flipDirection) {
                ForEach(FlipDirection.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

        case .mergeImages:
            Picker("拼接方向", selection: $session.parameters.mergeDirection) {
                ForEach(MergeDirection.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            integerRow("图片间距", value: $session.parameters.mergeSpacing)
            colorPicker("背景颜色", hex: $session.parameters.mergeBackgroundColorHex)
            formatPicker($session.parameters.mergeFormat)
            note("按队列顺序拼接为一张图片。")

        case .mergePDF:
            note("按队列顺序导出，每张图片占一页。")

        case .mergeGIF:
            slider("帧间隔", value: $session.parameters.gifFrameDelay, in: 0.05...2, step: 0.05,
                   display: "\(session.parameters.gifFrameDelay.formatted(.number.precision(.fractionLength(2)))) 秒")
            Stepper(value: $session.parameters.gifLoopCount, in: 0...100) {
                Text(session.parameters.gifLoopCount == 0 ? "无限循环" : "循环 \(session.parameters.gifLoopCount) 次")
            }
            note("以第一张图片为画布大小，其他图片按比例居中。")

        case .manualCrop:
            formatPicker($session.parameters.manualCropFormat)
            note("逐张调整选区，保存后继续裁剪下一张。")
        }
    }

    private var watermarkControls: some View {
        Group {
            Picker("水印类型", selection: $session.parameters.watermarkKind) {
                ForEach(WatermarkTypeKind.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if session.parameters.watermarkKind == .text {
                TextField("水印文字", text: $session.parameters.watermarkText)
                    .textFieldStyle(.roundedBorder)
                slider("文字大小", value: $session.parameters.watermarkTextSize, in: 12...120, step: 2,
                       display: "\(Int(session.parameters.watermarkTextSize)) px")
                colorPicker("文字颜色", hex: $session.parameters.watermarkTextColorHex)
            } else {
                HStack(spacing: 6) {
                    TextField("水印图片路径", text: $session.parameters.watermarkImagePath)
                        .textFieldStyle(.roundedBorder)
                    Button("选择…", action: chooseWatermarkImage)
                }
            }

            Divider()
            Toggle("平铺水印", isOn: $session.parameters.watermarkIsTiled).toggleStyle(.switch)
            if !session.parameters.watermarkIsTiled {
                Picker("位置", selection: $session.parameters.watermarkPosition) {
                    ForEach(WatermarkPosition.allCases) { Text($0.displayName).tag($0) }
                }
            }
            slider("旋转角度", value: $session.parameters.watermarkRotation, in: -180...180, step: 5,
                   display: "\(Int(session.parameters.watermarkRotation))°")
            slider("不透明度", value: $session.parameters.watermarkOpacity, in: 0.1...1, step: 0.05,
                   display: "\(Int((session.parameters.watermarkOpacity * 100).rounded()))%")
        }
    }

    private var paddingControls: some View {
        Group {
            Toggle("四边统一留白", isOn: $session.parameters.paddingUniform).toggleStyle(.switch)
            if session.parameters.paddingUniform {
                integerRow("留白宽度", value: $session.parameters.paddingValue)
            } else {
                Grid(horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow {
                        dimension("上（px）", value: $session.parameters.paddingTop)
                        dimension("下（px）", value: $session.parameters.paddingBottom)
                    }
                    GridRow {
                        dimension("左（px）", value: $session.parameters.paddingLeading)
                        dimension("右（px）", value: $session.parameters.paddingTrailing)
                    }
                }
            }
            colorPicker("背景颜色", hex: $session.parameters.paddingColorHex)
            slider("背景不透明度", value: $session.parameters.paddingOpacity, in: 0...1, step: 0.01,
                   display: "\(Int((session.parameters.paddingOpacity * 100).rounded()))%")
            Divider()
            integerRow("边框宽度", value: $session.parameters.paddingBorderWidth)
            if session.parameters.paddingBorderWidth > 0 {
                colorPicker("边框颜色", hex: $session.parameters.paddingBorderColorHex)
            }
        }
    }

    private func slider(
        _ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 1, display: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent(title) {
                Text(display).font(PluginTypography.value.font).foregroundStyle(.secondary)
            }
            PluginSettingsSlider(value: value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(display)
        }
    }

    private func dimension(_ title: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(PluginTypography.caption.font).foregroundStyle(.secondary)
            TextField(title, value: value, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
        }
        .frame(maxWidth: .infinity)
    }

    private func ratioField(_ title: String, value: Binding<Double>) -> some View {
        TextField(title, value: value, format: .number.grouping(.never))
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
    }

    private func integerRow(_ title: String, value: Binding<Int>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 5) {
                TextField(title, value: value, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                Text("px").foregroundStyle(.secondary)
            }
        }
    }

    private func note(_ message: String) -> some View {
        Text(message)
            .font(PluginTypography.detail.font)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func formatPicker(_ format: Binding<ImageBatchOutputFormat>) -> some View {
        Picker("导出格式", selection: format) {
            ForEach(ImageBatchOutputFormat.availableFormats) { Text($0.displayName).tag($0) }
        }
    }

    private func colorPicker(_ title: String, hex: Binding<String>) -> some View {
        ColorPicker(title, selection: Binding(
            get: { Color(cgColor: ImageBatchEngine.parseHexColor(hex.wrappedValue)) },
            set: { color in
                guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                hex.wrappedValue = String(
                    format: "#%02X%02X%02X",
                    Int((rgb.redComponent * 255).rounded()),
                    Int((rgb.greenComponent * 255).rounded()),
                    Int((rgb.blueComponent * 255).rounded())
                )
            }
        ), supportsOpacity: false)
    }
}
