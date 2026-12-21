#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CalcCore

enum CalcTheme {
    static var accent: Color { Calc84Palette.color(.accent) }
    static var display: Color { Calc84Palette.color(.surface) }
}

struct CalculationRecord: Identifiable {
    let id = UUID()
    let expression: String
    let result: String
    let degrees: Bool
    let scientific: Bool

    enum Part { case answer, expression, equation }

    func text(for part: Part) -> String {
        switch part {
        case .answer: return result
        case .expression: return expression
        case .equation: return "\(expression) = \(result)"
        }
    }

    @MainActor func copy(_ part: Part, to pasteboard: UIPasteboard) {
        pasteboard.setItems([[UTType.utf8PlainText.identifier: text(for: part)]], options: [.localOnly: true])
    }
}

private struct HistorySurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content.presentationBackground(Color(uiColor: .systemBackground))
        } else if #available(iOS 26.0, *) {
            // The system owns the glass at the medium detent and the transition to full height.
            content
        } else {
            content.presentationBackground(.thinMaterial)
        }
    }
}

struct CalculatorView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .largeTitle) private var scaledDisplaySize: CGFloat = 52
    private var displaySize: CGFloat {
        // Preserve the original caret metrics at accessibility sizes.
        textSize.isAccessibilitySize ? scaledDisplaySize : scaledDisplaySize * Calc84Layout.displayScale
    }
    @AppStorage("calculatorGlassTint") private var glassTintValue = GlassTint.plum.rawValue
    @Environment(\.calc84Theme) private var theme
    @State private var expression = ""
    @State private var entrySelection: NSRange?
    @State private var result = "0"
    @State private var degrees = true
    @State private var scientific = false
    @State private var didEvaluate = false
    @State private var calculationError: String?
    // Editing a computed/history value must never turn it into an access code.
    @State private var directCodeEntry = true
    @State private var access = false
    @State private var dismissingForBackground = false
    @State private var unlockInFlight = false
    @State private var showingHistory = false
    @State private var confirmingClear = false
    @State private var copyNotice: UUID?
    @State private var copyMessage = ""
    @State private var historyHeight: PresentationDetent = .medium
    @State private var showingSettings = false
    @State private var history: [CalculationRecord] = []
    private var ink: Color { Calc84Palette.color(.text, theme: theme) }
    private var glassTint: GlassTint { GlassTint(rawValue: glassTintValue) ?? .plum }
    private var displayValue: String { calculationError ?? (didEvaluate || expression.isEmpty ? result : expression) }
    private var isEditingEntry: Bool { !didEvaluate && calculationError == nil && !expression.isEmpty }
    private var selection: NSRange {
        let length = expression.utf16.count
        if let entrySelection, (0...length).contains(entrySelection.location),
           (0...(length - entrySelection.location)).contains(entrySelection.length) {
            return entrySelection
        }
        return NSRange(location: length, length: 0)
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            Group {
                if size.width >= 540, size.height >= 268, size.width > size.height * 1.25 {
                    wideCalculator(size)
                } else {
                    uprightCalculator(size)
                }
            }.background { Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea() }
        }
            .sheet(isPresented: $showingSettings) {
                NavigationStack {
                    ThemedForm {
                        Section { AppearanceSettingsCard() }
                        Section("Calculator") {
                            Toggle("Scientific buttons", isOn: $scientific)
                            Toggle("Use degrees", isOn: $degrees)
                        }
                        Section { LabeledContent(AppBrand.name, value: AppBrand.version) }
                    }.contentMargins(.top, 16, for: .scrollContent)
                        .navigationTitle("Calculator Settings").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingSettings = false } } }
                }.tint(Calc84Palette.color(.accent, theme: theme))
            }
            .sheet(isPresented: $showingHistory) {
                historySheet
                    .presentationDetents([.medium, .large], selection: $historyHeight)
                    .presentationDragIndicator(.visible)
                    .modifier(HistorySurface())
            }
            .fullScreenCover(isPresented: $access, onDismiss: {
                if !dismissingForBackground { vault.lock() }
                dismissingForBackground = false
            }) {
                // PrivateSpaceView also closes in response to the model locking.
                // That notification is a dismissal, not a second explicit Lock.
                PrivateSpaceView { access = false }.environmentObject(vault)
            }
            .alert("Couldn’t Complete", isPresented: Binding(get: { !access && vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
                Button("Close", role: .cancel) { vault.message = nil }
            } message: { Text(vault.message ?? "") }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    if access { dismissingForBackground = true }
                    vault.lock(forBackground: true); access = false; showingHistory = false; showingSettings = false
                    expression = ""; result = "0"; didEvaluate = false; directCodeEntry = true; calculationError = nil; history = []
                    entrySelection = nil
                }
            }
    }

    @ViewBuilder private var calculatorToolbar: some View {
        HStack(spacing: 8) {
            toolbarButton("History", symbol: "clock.arrow.circlepath") {
                historyHeight = textSize.isAccessibilitySize ? .large : .medium
                showingHistory = true
            }
            Spacer(minLength: 2)
            if !textSize.isAccessibilitySize { calculatorTitle }
            Spacer(minLength: 2)
            Menu {
                Button(scientific ? "Basic Calculator" : "Scientific Calculator") { scientific.toggle() }
                Button(degrees ? "Use Radians" : "Use Degrees") { degrees.toggle() }
            } label: {
                Image(systemName: "plus.forwardslash.minus").frame(width: 44, height: 44)
                    .dynamicTypeSize(.xSmall ... .xxxLarge)
                    .modifier(Calc84Glass(tint: glassTint, shape: Circle()))
            }.accessibilityLabel("Calculator mode")
            toolbarButton("Settings", symbol: "gearshape") { showingSettings = true }
        }.font(.title3.weight(.medium)).padding(.top, 6)
        if textSize.isAccessibilitySize { calculatorTitle.padding(.top, 8) }
    }

    private func scientificKeys(width: CGFloat, height: CGFloat, spacing: CGFloat) -> some View {
        let columns = width >= 6 * 44 + 5 * spacing ? 6 : 4
        let keys = ["(", ")", "sqrt", "^", "ln", "log", "sin", "cos", "tan", "e", "π", degrees ? "DEG" : "RAD"]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns), spacing: spacing) {
            ForEach(keys, id: \.self) { key in
                Button {
                    if key == "DEG" || key == "RAD" { degrees.toggle() } else { press(key) }
                } label: {
                    Text(key == "sqrt" ? "√" : key)
                        .font(.system(size: min(19, height * 0.36), weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).frame(height: height)
                        .contentShape(Rectangle())
                        .modifier(Calc84Glass(tint: glassTint, shape: Capsule()))
                }
            }
        }.buttonStyle(CalcKeyStyle())
    }

    private func numberPad(width: CGFloat, height: CGFloat, spacing: CGFloat) -> some View {
        let side = (width - 3 * spacing) / 4
        let shape = Calc84Layout.keyShape(height: height)
        return VStack(spacing: spacing) {
            HStack(spacing: spacing) {
                Button { press("⌫") } label: {
                    Image(systemName: "delete.left").font(.system(size: min(29, height * 0.39)))
                        .frame(width: side, height: height)
                        .modifier(Calc84Glass(tint: glassTint, shape: shape))
                }.accessibilityLabel(entrySelection == nil ? "Delete last character" : "Delete at caret")
                Button { press("AC") } label: {
                    Text("AC").font(.system(size: min(30, height * 0.43), design: .rounded))
                        .frame(width: side, height: height)
                        .modifier(Calc84Glass(tint: glassTint, shape: shape))
                }.accessibilityLabel("Clear all")
                    .contextMenu { Button("Clear Current Entry") { press("C") } }
                key("%", side: side, height: height)
                key("÷", side: side, height: height)
            }
            ForEach([["7", "8", "9", "×"], ["4", "5", "6", "−"], ["1", "2", "3", "+"], ["+/−", "0", ".", "="]], id: \.self) { row in
                HStack(spacing: spacing) { ForEach(row, id: \.self) { value in
                    key(value, side: side, height: height)
                } }
            }
        }.buttonStyle(CalcKeyStyle())
    }

    private func uprightCalculator(_ size: CGSize) -> some View {
        let width = min(390, max(min(size.width - 24, 294), size.width * 0.875))
        let spacing = min(8, max(6, width * 0.022))
        let side = (width - 3 * spacing) / 4
        let height = min(Calc84Layout.keyHeightLimit, scientific ? max(44, min(54, width * 0.132)) : side)
        let bottom = min(36, max(12, (size.height - 570) * 0.15))
        let panel = Calc84GlassGroup {
            VStack(spacing: 0) {
                calculatorToolbar
                Spacer(minLength: 12)
                calculatorDisplay(width: width - 2 * Calc84Layout.displayInset)
                if scientific {
                    scientificKeys(width: width, height: height, spacing: spacing).padding(.bottom, spacing)
                }
                numberPad(width: width, height: height, spacing: spacing).padding(.bottom, bottom)
            }.foregroundStyle(ink).frame(width: width)
                .frame(minHeight: size.height, alignment: .bottom).frame(maxWidth: .infinity)
        }
        return ViewThatFits(in: .vertical) {
            panel.fixedSize(horizontal: false, vertical: true)
            ScrollView { panel }
        }
    }

    private func wideCalculator(_ size: CGSize) -> some View {
        // Reserve the full five rows, including four 7-point gaps and the bottom inset.
        // Only the display column may need extra height for large type or scientific keys.
        let side = max(44, min(88, floor((size.height - 42) / 5), floor((size.width - 306) / 4)))
        let padWidth = side * 4 + 21
        let columnWidth = min(390, size.width - padWidth - 56)
        return Calc84GlassGroup {
            HStack(spacing: 24) {
                ScrollView {
                    VStack(spacing: 0) {
                        calculatorToolbar
                        Spacer(minLength: 12)
                        calculatorDisplay(width: columnWidth - 2 * Calc84Layout.displayInset)
                        if scientific {
                            scientificKeys(width: columnWidth, height: 44, spacing: 6).padding(.bottom, 8)
                        }
                    }
                    .frame(width: columnWidth)
                    .frame(minHeight: size.height)
                }
                .frame(width: columnWidth, height: size.height)
                .scrollBounceBehavior(.basedOnSize)
                numberPad(width: padWidth, height: min(side, Calc84Layout.keyHeightLimit), spacing: 7)
                    .frame(width: padWidth).padding(.bottom, 10)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var historySheet: some View {
        NavigationStack {
            Group {
                if history.isEmpty {
                    ContentUnavailableView("No Calculations", systemImage: "clock.arrow.circlepath",
                        description: Text("Tap equals to save a result. History clears when you leave the app."))
                } else {
                    List {
                        ForEach(history) { item in
                            historyRow(item)
                                .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20))
                                .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("History").navigationBarTitleDisplayMode(.inline)
            .alert("Clear History?", isPresented: $confirmingClear) {
                Button("Clear History", role: .destructive) { history.removeAll(); copyNotice = nil }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Your current calculation will stay on the display.") }
            .safeAreaInset(edge: .bottom) {
                if copyNotice != nil {
                    Label(copyMessage, systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .accessibilityHidden(true)
                }
            }
            .task(id: copyNotice) {
                guard let notice = copyNotice else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled, copyNotice == notice { copyNotice = nil }
            }
            .onDisappear { confirmingClear = false; copyNotice = nil }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear", role: .destructive) { confirmingClear = true }.disabled(history.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showingHistory = false } }
            }
        }
    }

    // A floating medium sheet scales its content down on iOS 26.
    // Leave room for that transform so the on-screen target stays above 44 points.
    private var historyTargetHeight: CGFloat { 48 }

    private func historyRow(_ item: CalculationRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                expression = item.result; result = item.result; didEvaluate = true
                entrySelection = nil; directCodeEntry = false; calculationError = nil; showingHistory = false
            } label: {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(verbatim: item.expression).font(.subheadline).foregroundStyle(.secondary)
                    Text(verbatim: item.result).font(.title.bold()).foregroundStyle(.primary)
                }
                .monospacedDigit().multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: historyTargetHeight, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Uses this answer in the calculator.")
            .contextMenu {
                Button("Edit Expression", systemImage: "pencil") { editHistoryExpression(item) }
                Button("Copy Expression", systemImage: "doc.on.doc") { copyHistory(item, .expression) }
                Button("Copy Result", systemImage: "equal") { copyHistory(item, .answer) }
            }
            .accessibilityAction(named: Text("Edit Expression")) { editHistoryExpression(item) }
            .accessibilityAction(named: Text("Copy Expression")) { copyHistory(item, .expression) }

            let layout = textSize >= .xxLarge
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                copyButton("Copy equation", icon: "doc.on.doc", item: item, part: .equation, id: "history.equation")
                copyButton("Copy answer", icon: "equal", item: item, part: .answer, id: "history.copy")
            }
        }
    }

    private func copyButton(_ title: LocalizedStringKey, icon: String, item: CalculationRecord,
                            part: CalculationRecord.Part, id: String) -> some View {
        Button { copyHistory(item, part) } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .labelStyle(.titleAndIcon)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: historyTargetHeight)
                .background(Color.primary.opacity(contrast == .increased ? 0.17 : 0.09), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(verbatim: item.text(for: part)))
        .accessibilityHint("Keeps your current calculation in place.")
        .accessibilityIdentifier(id)
    }

    private func editHistoryExpression(_ item: CalculationRecord) {
        expression = item.expression
        result = item.result
        degrees = item.degrees
        scientific = item.scientific
        didEvaluate = false
        directCodeEntry = false
        calculationError = nil
        entrySelection = NSRange(location: expression.utf16.count, length: 0)
        showingHistory = false
    }

    private func copyHistory(_ item: CalculationRecord, _ part: CalculationRecord.Part) {
        item.copy(part, to: .general)
        switch part {
        case .answer: copyMessage = String(localized: "Answer copied")
        case .equation: copyMessage = String(localized: "Equation copied")
        case .expression: copyMessage = String(localized: "Expression copied")
        }
        copyNotice = UUID()
        UIAccessibility.post(notification: .announcement, argument: copyMessage)
    }

    private func calculatorDisplay(width: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            let previous = (didEvaluate || calculationError != nil) && expression != displayValue ? expression : ""
            if !previous.isEmpty {
                ScrollView(.horizontal) {
                    Text(previous).font(.title3).monospacedDigit().fixedSize()
                        .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                        .frame(minWidth: width, alignment: .trailing)
                }.defaultScrollAnchor(.trailing).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(" ").font(.title3).accessibilityHidden(true)
            }
            primaryDisplay(width: width)
        }.frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, Calc84Layout.displayInset)
            .padding(.vertical, Calc84Layout.displayPadding)
            .background(Calc84Layout.displayBackground(theme: theme), in: RoundedRectangle(cornerRadius: 24))
            .padding(.bottom, 18)
    }

    private func primaryDisplay(width: CGFloat) -> some View {
        Group {
            if let calculationError {
                Label(calculationError, systemImage: "exclamationmark.circle.fill")
                    .font(.title2.weight(.semibold)).multilineTextAlignment(.trailing)
                    .foregroundStyle(Calc84Palette.warning(theme: theme))
                    .fixedSize(horizontal: false, vertical: true)
            } else if isEditingEntry {
                let largeFont = entryFont(size: displaySize)
                let largeWidth = (expression as NSString).size(withAttributes: [.font: largeFont]).width
                let font = largeWidth + 2 <= width ? largeFont : entryFont(size: scaledDisplaySize * 34 / 52)
                CalculatorEntryView(expression: expression, width: width, font: font, ink: UIColor(ink), range: selection,
                                    selection: $entrySelection)
                    .frame(width: width, height: ceil(font.lineHeight) + 2)
            } else {
                ViewThatFits(in: .horizontal) {
                    Text(displayValue).font(.system(size: displaySize, design: .rounded)).fixedSize()
                    ScrollViewReader { reader in
                        ScrollView(.horizontal) {
                            HStack(spacing: 0) {
                                Text(displayValue).font(.system(size: scaledDisplaySize * 34 / 52, design: .rounded)).fixedSize()
                                Color.clear.frame(width: 1).id("resultEnd")
                            }
                        }.defaultScrollAnchor(.trailing)
                            .onChange(of: displayValue) { _, _ in reader.scrollTo("resultEnd", anchor: .trailing) }
                    }.fixedSize(horizontal: false, vertical: true)
                }.monospacedDigit()
            }
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel("Calculator display")
            .accessibilityValue(displayValue)
            .accessibilityActions {
                if isEditingEntry {
                    Button("Move caret left") { moveCaret(forward: false) }
                    Button("Move caret right") { moveCaret(forward: true) }
                }
            }
    }

    private func entryFont(size: CGFloat) -> UIFont {
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        return UIFont(descriptor: font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor, size: size)
    }

    private func moveCaret(forward: Bool) {
        let text = expression as NSString
        let range = selection
        let edge = forward ? NSMaxRange(range) : range.location
        let offset: Int
        if range.length > 0 || (forward ? edge == text.length : edge == 0) {
            offset = edge
        } else {
            let character = text.rangeOfComposedCharacterSequence(at: forward ? edge : edge - 1)
            offset = forward ? NSMaxRange(character) : character.location
        }
        entrySelection = NSRange(location: offset, length: 0)
        if offset == 0 {
            UIAccessibility.post(notification: .announcement, argument: "Start of expression")
        } else {
            let previous = text.rangeOfComposedCharacterSequence(at: offset - 1)
            UIAccessibility.post(notification: .announcement, argument: "After \(text.substring(with: previous)), position \(offset) of \(text.length)")
        }
    }

    private func replaceEntry(_ range: NSRange, with replacement: String) {
        expression = (expression as NSString).replacingCharacters(in: range, with: replacement)
        if entrySelection != nil {
            entrySelection = expression.isEmpty ? nil : NSRange(location: range.location + replacement.utf16.count, length: 0)
        }
    }

    private func toolbarButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle())
                .dynamicTypeSize(.xSmall ... .xxxLarge)
        }.accessibilityLabel(title)
            .modifier(Calc84Glass(tint: glassTint, shape: Circle()))
    }
    private var calculatorTitle: some View {
        Text(AppBrand.name).font(.headline.weight(.semibold))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private func key(_ value: String, side: CGFloat, height: CGFloat) -> some View {
        if value == "=" {
            if #available(iOS 26.0, *) {
                modernEquals(side: side, height: height)
            } else {
                // SwiftUI on iOS 17 can consume the tap when a high-priority hold fails.
                // Keep the same appearance and give the native button both actions.
                CalculatorEqualsButton(evaluate: { press("=") }, hold: unlockLibrary)
                    .frame(width: side, height: height)
                    .background(Calc84Palette.color(.accent, theme: theme), in: Calc84Layout.keyShape(height: height))
                    .overlay {
                        Text("=")
                            .font(.system(size: min(36, side * 0.44, height * 0.50), weight: .semibold, design: .rounded))
                            .foregroundStyle(Calc84Palette.color(.onAccent, theme: theme))
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
            }
        } else { keyFace(value, side: side, height: height) }
    }

    private func modernEquals(side: CGFloat, height: CGFloat) -> some View {
        keyFace("=", side: side, height: height)
            // Recognize at the threshold while still held; a short tap remains Equals.
            .highPriorityGesture(LongPressGesture(minimumDuration: 0.5, maximumDistance: 10)
                .onEnded { _ in unlockLibrary() })
            .accessibilityAction(named: "Hold Equals") { unlockLibrary() }
    }
    private func keyFace(_ value: String, side: CGFloat, height: CGFloat) -> some View {
        let operation = ["÷", "×", "−", "+", "="].contains(value)
        let shape = Calc84Layout.keyShape(height: height)
        let solid = value == "=" || (operation && (reduceTransparency || contrast == .increased))
        return Button { press(value) } label: {
            let face = Text(value)
                .font(.system(size: min(36, side * 0.44, height * 0.50), weight: operation ? .semibold : .regular, design: .rounded))
                .frame(width: side, height: height)
                .foregroundStyle(Calc84Palette.color(solid ? .onAccent : operation ? .accent : .text, theme: theme))
            if solid {
                face.background(Calc84Palette.color(.accent, theme: theme), in: shape)
            } else {
                face.modifier(Calc84Glass(tint: glassTint, shape: shape))
                    .overlay(shape.strokeBorder(Calc84Palette.color(.accent, theme: theme)
                        .opacity(operation ? 0.32 : 0), lineWidth: 1).allowsHitTesting(false))
            }
        }.accessibilityLabel(label(for: value))
    }
    private func unlockLibrary() {
        guard directCodeEntry, !didEvaluate, expression.isEmpty || VaultCode.valid(expression),
              scenePhase == .active, !access, !unlockInFlight, !vault.busy else { return }
        let code = expression
        unlockInFlight = true
        Task {
            defer { unlockInFlight = false }
            if await vault.enter(code: code) {
                guard expression == code, directCodeEntry, !didEvaluate, scenePhase == .active else {
                    vault.lock(forBackground: scenePhase == .background); return
                }
                expression = ""; result = "0"; didEvaluate = false; directCodeEntry = true; calculationError = nil
                entrySelection = nil
                // Authentication stays unchanged; only the successful reveal skips the modal slide.
                var reveal = Transaction(animation: nil)
                reveal.disablesAnimations = true
                withTransaction(reveal) { access = true }
            }
        }
    }
    private func press(_ value: String) {
        calculationError = nil
        switch value {
        case "AC":
            expression = ""; result = "0"; didEvaluate = false; directCodeEntry = true; entrySelection = nil
        case "C":
            expression = Calculator.clearEntry(expression)
            result = "0"; didEvaluate = false; entrySelection = nil
            if expression.isEmpty { directCodeEntry = true }
        case "⌫":
            let range = selection
            if range.length > 0 {
                replaceEntry(range, with: "")
            } else if range.location > 0 {
                let previous = (expression as NSString).rangeOfComposedCharacterSequence(at: range.location - 1)
                replaceEntry(previous, with: "")
            }
            didEvaluate = false
            if expression.isEmpty {
                result = "0"
                directCodeEntry = true
            }
        case "2nd": scientific.toggle()
        case "=":
            directCodeEntry = false
            do {
                result = Calculator.display(try Calculator.evaluate(expression, degrees: degrees))
                if !VaultCode.isDirectEntry(expression, evaluated: false) {
                    let record = CalculationRecord(expression: expression, result: result, degrees: degrees, scientific: scientific)
                    history.insert(record, at: 0)
                    history = Array(history.prefix(30))
                }
                didEvaluate = true; entrySelection = nil
            }
            catch {
                calculationError = error.localizedDescription; didEvaluate = false
                UIAccessibility.post(notification: .announcement, argument: error.localizedDescription)
            }
        case "+/−":
            guard !expression.isEmpty, expression.count < 252 else { return }
            directCodeEntry = false
            expression = Calculator.toggleSign(didEvaluate ? result : expression); didEvaluate = false; entrySelection = nil
        default:
            guard expression.count < 248 else { return }
            if didEvaluate {
                let continuesResult = ["+", "−", "×", "÷", "^", "%"].contains(value)
                expression = continuesResult ? result : ""
                directCodeEntry = !continuesResult
                didEvaluate = false
            }
            directCodeEntry = directCodeEntry && value.count == 1 && "0123456789".contains(value)
            let token = ["sin", "cos", "tan", "sqrt", "ln", "log"].contains(value) ? value + "(" : value
            replaceEntry(selection, with: token)
        }
    }

    private func label(for key: String) -> String {
        ["2nd": "Scientific functions", "⌫": "Delete last character", "AC": "Clear all", "C": "Clear current entry", "+/−": "Change sign",
         "÷": "Divide", "×": "Multiply", "−": "Subtract", "+": "Add", "=": "Equals",
         "^": "Power", "sqrt": "Square root", "π": "Pi", "%": "Percent" ][key] ?? key
    }
}

// A recognized long press cancels the button tracking before it can send touchUpInside.
// A short tap follows UIButton's ordinary activation path, including VoiceOver.
private struct CalculatorEqualsButton: UIViewRepresentable {
    let evaluate: () -> Void
    let hold: () -> Void

    final class Key: UIButton {
        var evaluate: (() -> Void)?
        var hold: (() -> Void)?
        override var isHighlighted: Bool {
            didSet { backgroundColor = isHighlighted ? UIColor.black.withAlphaComponent(0.16) : .clear }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = min(bounds.width, bounds.height) / 2
        }
        @objc func calculate() { evaluate?() }
        @objc func longPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began else { return }
            cancelTracking(with: nil)
            hold?()
        }
    }

    func makeUIView(context: Context) -> Key {
        let key = Key(frame: .zero)
        key.isAccessibilityElement = true
        key.accessibilityIdentifier = "Equals"
        key.accessibilityLabel = String(localized: "Equals")
        key.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "Hold Equals")) { [weak key] _ in
                guard let action = key?.hold else { return false }
                action()
                return true
            }
        ]
        key.addTarget(key, action: #selector(Key.calculate), for: .touchUpInside)
        let recognizer = UILongPressGestureRecognizer(target: key, action: #selector(Key.longPress(_:)))
        recognizer.minimumPressDuration = 0.5
        recognizer.allowableMovement = 10
        recognizer.cancelsTouchesInView = true
        key.addGestureRecognizer(recognizer)
        return key
    }

    func updateUIView(_ key: Key, context: Context) {
        key.evaluate = evaluate
        key.hold = hold
    }
}

private struct CalculatorEntryView: UIViewRepresentable {
    let expression: String
    let width: CGFloat
    let font: UIFont
    let ink: UIColor
    let range: NSRange
    @Binding var selection: NSRange?

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIView(context: Context) -> EntryTextView {
        let view = EntryTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        let caretTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.placeCaret(_:)))
        caretTap.cancelsTouchesInView = false
        caretTap.delegate = context.coordinator
        // Keep the single-tap correction from collapsing UIKit's double-tap selection.
        let numberTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.selectNumber(_:)))
        numberTap.numberOfTapsRequired = 2
        numberTap.cancelsTouchesInView = false
        numberTap.delegate = context.coordinator
        caretTap.require(toFail: numberTap)
        view.addGestureRecognizer(numberTap)
        view.addGestureRecognizer(caretTap)
        view.inputView = UIView(frame: .zero)
        if let drop = view.textDropInteraction { view.removeInteraction(drop) }
        view.textDragInteraction?.isEnabled = false
        view.backgroundColor = .clear
        view.textAlignment = .right
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.widthTracksTextView = false
        view.contentInsetAdjustmentBehavior = .never
        view.showsVerticalScrollIndicator = false
        view.isDirectionalLockEnabled = true
        return view
    }

    func updateUIView(_ view: EntryTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.selection = $selection
        coordinator.isUpdating = true
        defer { coordinator.isUpdating = false }

        let fontChanged = view.font != font
        if fontChanged { view.font = font }
        if view.textColor != ink {
            view.textColor = ink
            view.tintColor = ink
        }
        let textWidth = (expression as NSString).size(withAttributes: [.font: font]).width
        let containerSize = CGSize(width: max(width, ceil(textWidth) + 2), height: .greatestFiniteMagnitude)
        let sizeChanged = view.textContainer.size != containerSize
        if sizeChanged { view.textContainer.size = containerSize }

        let textChanged = view.text != expression
        if textChanged { view.text = expression }
        let selectionChanged = view.selectedRange != range
        if selectionChanged { view.selectedRange = range }
        if selection != nil, !view.isFirstResponder {
            view.becomeFirstResponder()
            view.selectedRange = range
        }
        if textChanged || selectionChanged || sizeChanged || fontChanged {
            view.layoutManager.ensureLayout(for: view.textContainer)
            view.scrollRangeToVisible(range)
        }
    }

    final class EntryTextView: UITextView {
        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            (action == #selector(select(_:)) || action == #selector(selectAll(_:))) &&
                super.canPerformAction(action, withSender: sender)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var selection: Binding<NSRange?>
        var isUpdating = false

        init(selection: Binding<NSRange?>) { self.selection = selection }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

        @objc func selectNumber(_ tap: UITapGestureRecognizer) {
            guard let view = tap.view as? UITextView, let original = view.text,
                  !original.isEmpty, original.utf8.allSatisfy({ (48...57).contains($0) }),
                  let glyphs = view.textRange(from: view.beginningOfDocument, to: view.endOfDocument),
                  view.firstRect(for: glyphs).insetBy(dx: -4, dy: -4).contains(tap.location(in: view)) else { return }
            // A plain digit run has one unambiguous selection. Keep UIKit's normal
            // word selection for expressions, punctuation, and long presses.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, view.window != nil, view.text == original else { return }
                let range = NSRange(location: 0, length: original.utf16.count)
                view.becomeFirstResponder()
                if view.selectedRange != range { view.selectedRange = range }
                self.selection.wrappedValue = range
            }
        }

        @objc func placeCaret(_ tap: UITapGestureRecognizer) {
            guard let view = tap.view as? UITextView,
                  let position = view.closestPosition(to: tap.location(in: view)) else { return }
            let range = NSRange(location: view.offset(from: view.beginningOfDocument, to: position), length: 0)
            let original = view.text
            // Apply after UIKit's word-level first-tap placement. Double-tap and long-press
            // selection still use the native text interactions.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, view.window != nil, view.text == original,
                      view.selectedRange.length == 0 else { return }
                view.becomeFirstResponder()
                view.selectedRange = range
                self.selection.wrappedValue = range
                view.scrollRangeToVisible(range)
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isUpdating, textView.isFirstResponder else { return }
            let range = textView.selectedRange
            guard Range(range, in: textView.text) != nil else { return }
            selection.wrappedValue = range
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            // All mutations go through the calculator keypad and its direct-entry checks.
            false
        }
    }
}

struct CalcKeyStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 1), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}
#endif
