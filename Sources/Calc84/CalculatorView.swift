#if os(iOS)
import SwiftUI
import WidgetKit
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

private struct ModeAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct CalculatorView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.layoutDirection) private var layoutDirection
    @ScaledMetric(relativeTo: .largeTitle) private var scaledDisplaySize: CGFloat = 52
    @State private var second = false
    @State private var memory: Double?
    @Environment(\.calc84Theme) private var theme
    @State private var expression = ""
    @State private var entrySelection: NSRange?
    @State private var result = "0"
    @State private var degrees = true
    @AppStorage("calculator.scientific") private var scientific = true
    @State private var didEvaluate = false
    @State private var concealedResult = false
    // Keep provenance, never a second copy of the number. An operator, partial
    // deletion, short result or memory recall must not make a held entry public.
    @State private var heldEntry = false
    @State private var heldMemory = false
    @State private var calculationError: String?
    // Editing a computed/history value must never turn it into an access code.
    @State private var directCodeEntry = true
    @State private var access = false
    @State private var presentedGeneration: UUID?
    @State private var unlockRequest: UUID?
    @State private var showingHistory = false
    @State private var confirmingClear = false
    @State private var copyNotice: UUID?
    @State private var copyMessage = ""
    @State private var historyHeight: PresentationDetent = .medium
    @State private var showingSettings = false
    @State private var quickCamera: QuickCamera?
    @AppStorage(CameraIcon.preference) private var cameraIcon = CameraIcon.system
    @ObservedObject private var cameraShortcut = CameraShortcut.shared
    @State private var cameraArrival = CameraArrival.idle
    @State private var sheetInFlight = false
    // Navigation bar, Appearance card and version. iOS adds the bottom safe area.
    private static let compactSettings = PresentationDetent.height(288)
    @State private var settingsHeight = CalculatorView.compactSettings
    private var initialSettingsHeight: PresentationDetent {
        textSize >= .xxLarge ? .large : Self.compactSettings
    }
    @State private var showingMode = false
    @State private var modeFrame = CGRect.null
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var history: [CalculationRecord] = []
    @AppStorage(EmergencyAccess.enabledKey) private var doubleEquals = false
    @State private var pair = EqualsPair()
    @State private var pendingRecord: CalculationRecord?
    @State private var commitTask: Task<Void, Never>?
    private var ink: Color { Calc84Palette.color(.text, theme: theme) }
    private var canvas: Color { Calc84Palette.color(.canvas, theme: theme) }
    private var functionFill: Color { Calc84Palette.color(.surface, theme: theme) }
    private var operatorFill: Color { Calc84Palette.color(.accent, theme: theme) }
    private var operatorInk: Color { Calc84Palette.color(.onAccent, theme: theme) }
    private var displayValue: String {
        // An edit can collapse an empty sign group. Neither the readout nor
        // memory should reuse an earlier answer after a new entry begins.
        calculationError ?? (didEvaluate ? result : (expression.isEmpty ? "0" : expression))
    }
    private var concealReadout: Bool {
        // A standalone entry stays private after tapping Equals, including repeated
        // Equals. A recalled answer or a genuine equation can still be spoken.
        heldEntry || (didEvaluate ? concealedResult : CalculatorReadoutPrivacy.concealsEntry(expression))
    }
    private var checkingEmptyEntry: Bool { unlockRequest != nil && expression.isEmpty }
    private var editableSelection: Binding<NSRange?> {
        Binding(get: { entrySelection }, set: { value in
            if entrySelection != value { unlockRequest = nil }
            entrySelection = value
        })
    }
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
                if size.width >= 540, size.height >= 300, size.width > size.height * 1.25 {
                    wideCalculator(size)
                } else {
                    uprightCalculator(size)
                }
            }.foregroundStyle(ink)
                .tint(ink)
                .background { canvas.ignoresSafeArea() }
                // Keep the menu outside the underlying calculator's focus group.
                .accessibilityElement(children: .contain)
                .accessibilityHidden(showingMode)
                .overlayPreferenceValue(ModeAnchor.self) { anchor in
                    if showingMode, let anchor {
                        GeometryReader { proxy in
                            modeOverlay(source: proxy[anchor], available: proxy.size)
                        }
                        .accessibilityElement(children: .contain)
                        .transition(reduceMotion ? .opacity : .offset(y: -8).combined(with: .opacity))
                    }
                }
        }
            .background {
                if !access && quickCamera == nil && !showingSettings && !showingHistory && !showingMode {
                    Button(action: { press("=") }) { Color.clear }
                        .keyboardShortcut("=", modifiers: [])
                        .frame(width: 0, height: 0).clipped().opacity(0).accessibilityHidden(true)
                }
            }
            .sheet(isPresented: $showingSettings, onDismiss: previousSheetDismissed) {
                NavigationStack {
                    ThemedForm {
                        Section { AppearanceSettingsCard(onOpen: { settingsHeight = .large }) }
                        Section { LabeledContent(AppBrand.name, value: AppBrand.version) }
                    }.contentMargins(.top, 16, for: .scrollContent)
                        .onAppear { settingsHeight = initialSettingsHeight }
                        .navigationTitle("Calculator Settings").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingSettings = false } } }
                }.tint(Calc84Palette.color(.accent, theme: theme))
                    .onAppear { sheetInFlight = true }
                    .presentationDetents([Self.compactSettings, .large], selection: $settingsHeight)
                    .presentationDragIndicator(.visible)
                    .onChange(of: textSize) { _, size in
                        if size >= .xxLarge { settingsHeight = .large }
                    }
            }
            .sheet(isPresented: $showingHistory, onDismiss: previousSheetDismissed) {
                historySheet
                    .onAppear { sheetInFlight = true }
                    .presentationDetents([.medium, .large], selection: $historyHeight)
                    .presentationDragIndicator(.visible)
                    .modifier(HistorySurface())
            }
            .fullScreenCover(item: $quickCamera, onDismiss: previousSheetDismissed) { camera in
                QuickCameraView(camera: camera)
                    .onAppear { sheetInFlight = true }
            }
            .fullScreenCover(isPresented: $access, onDismiss: {
                // A privacy lock already retired this session. A delayed sheet
                // dismissal must not discard an encrypted backup waiting to save.
                if presentedGeneration == vault.generation { vault.lock() }
                presentedGeneration = nil
                previousSheetDismissed()
            }) {
                // PrivateSpaceView also closes in response to the model locking.
                // That notification is a dismissal, not a second explicit Lock.
                PrivateSpaceView { access = false }.environmentObject(vault)
                    .onAppear { sheetInFlight = true }
            }
            .alert("Couldn’t Complete", isPresented: Binding(get: { !access && vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
                Button("Close", role: .cancel) { vault.message = nil }
            } message: { Text(vault.message ?? "") }
            .onAppear { CalculatorActivity.shared.reconcile() }
            .onChange(of: cameraShortcut.pending, initial: true) { _, pending in
                if pending { receiveCameraShortcut() }
            }
            .onContinueUserActivity(CameraShortcut.widgetKind) { activity in
                guard activity.userInfo?[WidgetCenter.UserInfoKey.kind] as? String == CameraShortcut.widgetKind else { return }
                cameraShortcut.request()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                presentRequestedCamera()
            }
            .onContinueUserActivity(NSUserActivityTypeLiveActivity) { _ in
                vault.returnForPublicShortcut()
            }
            .onReceive(vault.privacyInterruption) { background in
                cameraArrival = .idle
                cameraShortcut.consume()
                unlockRequest = nil
                finishPair(discard: true)
                // Public appearance settings can own a system icon prompt.
                // All input, history and private presentations still retire.
                let inPublicSettings = showingSettings && !access && !background
                var hide = Transaction(animation: nil)
                hide.disablesAnimations = true
                withTransaction(hide) {
                    presentedGeneration = nil
                    access = false
                    if quickCamera?.deactivate(background: background) == true { quickCamera = nil }
                    showingHistory = false
                    showingMode = false
                    if !inPublicSettings { showingSettings = false }
                    expression = ""; result = "0"; didEvaluate = false; directCodeEntry = true
                    concealedResult = false; calculationError = nil; history = []; entrySelection = nil
                    memory = nil; second = false
                    heldEntry = false; heldMemory = false
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { vault.protectSession(background: true) }
                if phase == .active { presentRequestedCamera() }
            }
    }

    private func receiveCameraShortcut() {
        guard cameraShortcut.consume(), quickCamera == nil, cameraArrival == .idle else { return }
        // The binding can go false before the last presentation has detached.
        let dismissing = sheetInFlight || access || showingSettings || showingHistory
        vault.returnForPublicShortcut()
        cameraArrival.prepare(dismissing: dismissing)
        presentRequestedCamera()
    }

    private func previousSheetDismissed() {
        sheetInFlight = false
        cameraArrival.didDismiss()
        presentRequestedCamera()
    }

    private func presentRequestedCamera() {
        guard cameraArrival.take(active: scenePhase == .active,
                                 protectedDataAvailable: UIApplication.shared.isProtectedDataAvailable) else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { openCamera() }
    }

    private func openCamera() {
        guard scenePhase == .active, !access, !showingSettings, !showingHistory, !showingMode,
              quickCamera == nil, !vault.unlocked else { return }
        unlockRequest = nil
        finishPair()
        let engine = vault.engine
        quickCamera = QuickCamera { try await engine.identifier() }
    }

    private func calculatorToolbar(width: CGFloat) -> some View {
        Calc84GlassGroup {
            HStack(spacing: 8) {
                toolbarButton("History", symbol: "list.bullet") {
                    finishPair()
                    historyHeight = textSize.isAccessibilitySize ? .large : .medium
                    showingHistory = true
                }
                toolbarButton("Settings", symbol: "gearshape") {
                    finishPair()
                    settingsHeight = initialSettingsHeight
                    showingSettings = true
                }
                Spacer(minLength: 2)
                Button {
                    unlockRequest = nil
                    finishPair()
                    setModeMenu(true)
                } label: {
                    VStack(spacing: 1.5) {
                        RoundedRectangle(cornerRadius: 0.8).frame(width: 10, height: 4)
                        ForEach(0..<3, id: \.self) { _ in
                            HStack(spacing: 1.5) {
                                ForEach(0..<3, id: \.self) { _ in
                                    Circle().frame(width: 2.3, height: 2.3)
                                }
                            }
                        }
                    }
                    .frame(width: 14, height: 19)
                    .overlay(RoundedRectangle(cornerRadius: 2.5).stroke(lineWidth: 1.5))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .modifier(CalculatorToolbarSurface(shape: Circle(), ink: ink, fill: functionFill))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Calculator mode")
                .accessibilityValue(scientific ? "Scientific" : "Basic")
                .accessibilityHidden(showingMode)
                .anchorPreference(key: ModeAnchor.self, value: .bounds) { $0 }
                Button(action: openCamera) {
                    Group {
                        if cameraIcon == .system { Image(systemName: "camera") }
                        else { CameraGlyph(icon: cameraIcon).frame(width: 24, height: 24) }
                    }
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                    .dynamicTypeSize(.xSmall ... .xxxLarge)
                }
                .accessibilityLabel("Camera")
                .modifier(CalculatorToolbarSurface(shape: Circle(), ink: ink, fill: functionFill))
                .accessibilityHidden(showingMode)
            }.font(.system(size: 20, weight: .regular))
        }.frame(width: width)
            .transaction { if reduceMotion { $0.animation = nil } }
    }

    private func setModeMenu(_ open: Bool) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.32, dampingFraction: 1)) {
            showingMode = open
        }
    }

    private func modeRow(_ title: LocalizedStringKey, label: LocalizedStringKey? = nil,
                         selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            setModeMenu(false)
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.body.weight(.semibold))
                    .foregroundStyle(operatorFill).opacity(selected ? 1 : 0).frame(width: 20)
                    .accessibilityHidden(true)
                Text(title).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(CalcKeyStyle())
        .accessibilityLabel(label ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func modeOverlay(source: CGRect, available: CGSize) -> some View {
        // Align to the glyph's trailing edge without changing any toolbar frames.
        let width = min(textSize.isAccessibilitySize ? 360 : 224, available.width - 16)
        let trailing = layoutDirection == .rightToLeft ? available.width - source.minX : source.maxX
        let leading = min(max(8, trailing - width), available.width - width - 8)
        let y = max(0, source.maxY + 8)
        let rows = VStack(spacing: 0) {
            modeRow("Basic", label: "Basic Calculator", selected: !scientific) { scientific = false }
            modeRow("Scientific", label: "Scientific Calculator", selected: scientific) { scientific = true }
            Divider().padding(.horizontal, 14)
            modeRow("Degrees", selected: degrees) { degrees = true }
            modeRow("Radians", selected: !degrees) { degrees = false }
        }.padding(.vertical, 4).foregroundStyle(ink).font(.body)
        return ZStack(alignment: .topLeading) {
            Button { setModeMenu(false) } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close calculator menu")
            .accessibilitySortPriority(-1)
            .keyboardShortcut(.cancelAction)
            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(width: width)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { modeFrame = $0 }
            .modifier(CalculatorToolbarSurface(shape: RoundedRectangle(cornerRadius: 24),
                                               ink: ink, fill: functionFill, interactive: false))
            .frame(maxHeight: max(44, available.height - y - 8), alignment: .top)
            .padding(.leading, leading).padding(.top, y)
        }
        .accessibilityAction(.escape) { setModeMenu(false) }
    }

    private func scientificKeys(width: CGFloat, height: CGFloat, spacing: CGFloat) -> some View {
        ScientificPad(width: width, height: height, spacing: spacing, degrees: degrees,
                      second: second, hasMemory: memory != nil, ink: ink, fill: functionFill,
                      menuOpen: showingMode, action: press)
    }

    private func numberPad(width: CGFloat, height: CGFloat, spacing: CGFloat) -> some View {
        let side = (width - 3 * spacing) / 4
        return VStack(spacing: spacing) {
            HStack(spacing: spacing) {
                keyFace("⌫", side: side, height: height)
                keyFace("AC", side: side, height: height)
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
        let toolbarWidth = min(430, max(min(size.width - 16, 304), size.width * 0.875))
        let compact = size.height < 700
        let basic = BasicKeypadLayout(available: size)
        let width = scientific ? toolbarWidth : basic.width
        let spacing: CGFloat = scientific ? (compact ? 5 : 8) : basic.gap
        let height = scientific ? max(44, min(54, floor(width * 0.132), floor((size.height - 215) / 10))) : basic.keyHeight
        let bottom = scientific ? min(40, max(8, (size.height - 620) * 0.28))
                                : basic.bottomInset
        let panel = VStack(spacing: 0) {
            calculatorToolbar(width: toolbarWidth).padding(.top, compact ? 2 : 6)
            Spacer(minLength: compact ? 2 : 8)
            calculatorDisplay(width: width, compact: compact, landscape: false, basicSize: basic.resultSize)
                .padding(.bottom, compact ? 5 : 10)
            if scientific {
                scientificKeys(width: width, height: height, spacing: spacing).padding(.bottom, spacing)
            }
            // A mode change replaces all twenty key frames at once. Give
            // the new pad fresh hit regions, keeping input in CalculatorView.
            numberPad(width: width, height: height, spacing: spacing)
                .id(scientific).transition(.identity).padding(.bottom, bottom)
        }.frame(width: max(width, toolbarWidth))
            .frame(minHeight: size.height, alignment: .bottom).frame(maxWidth: .infinity)
        return ViewThatFits(in: .vertical) {
            panel.fixedSize(horizontal: false, vertical: true)
            ScrollView { panel }.scrollBounceBehavior(.basedOnSize)
        }
    }

    @ViewBuilder private func wideCalculator(_ size: CGSize) -> some View {
        if scientific {
            let gap: CGFloat = size.height < 350 ? 5 : 8
            let width = min(990, size.width - 32)
            let cell = (width - gap * 9) / 10
            let height = max(44, min(cell, 68, floor((size.height - 86 - gap * 4) / 5)))
            let top = size.height - 5 * height - 4 * gap - 14
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    calculatorToolbar(width: 222)
                    calculatorDisplay(width: width - 234, compact: top < 90, landscape: true)
                }.frame(height: top)
                HStack(spacing: gap) {
                    scientificKeys(width: cell * 6 + gap * 5, height: height, spacing: gap)
                    numberPad(width: cell * 4 + gap * 3, height: height, spacing: gap)
                }
            }.frame(width: width).padding(.bottom, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let side = max(44, min(88, floor((size.height - 42) / 5), floor((size.width - 306) / 4)))
            let padWidth = side * 4 + 21
            let columnWidth = min(390, size.width - padWidth - 56)
            HStack(spacing: 24) {
                ScrollView {
                    VStack(spacing: 0) {
                        calculatorToolbar(width: columnWidth).padding(.top, 6)
                        Spacer(minLength: 12)
                        calculatorDisplay(width: columnWidth, compact: false, landscape: false).padding(.bottom, 10)
                    }
                    .frame(width: columnWidth)
                    .frame(minHeight: size.height)
                }
                .frame(width: columnWidth, height: size.height)
                // Let the glass toolbar cast its shadow past the column.
                // Long expressions still clip in their own horizontal scrollers.
                .scrollClipDisabled()
                .scrollBounceBehavior(.basedOnSize)
                numberPad(width: padWidth, height: side, spacing: 7)
                    .frame(width: padWidth).padding(.bottom, 10)
            }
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
                Button("Clear History", role: .destructive) { finishPair(discard: true); history.removeAll(); copyNotice = nil; CalculatorActivity.shared.clear() }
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
                    Button("Clear", role: .destructive) { confirmingClear = true }
                        .disabled(history.isEmpty && !EmergencyAccess.share)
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
                expression = item.result; result = item.result; didEvaluate = true; concealedResult = false
                heldEntry = false
                entrySelection = nil; directCodeEntry = false; calculationError = nil; showingHistory = false
            } label: {
                VStack(alignment: .trailing, spacing: 3) {
                    // The operator color shows through the medium glass sheet.
                    // Keep the hierarchy in the type sizes and use full ink on both lines.
                    Text(verbatim: item.expression).font(.subheadline).foregroundStyle(ink)
                    Text(verbatim: item.result).font(.title.bold()).foregroundStyle(ink)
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
                .foregroundStyle(ink)
                .background(ink.opacity(contrast == .increased ? 0.17 : 0.09), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(verbatim: item.text(for: part)))
        .accessibilityHint("Keeps your current calculation in place.")
        .accessibilityIdentifier(id)
    }

    private func editHistoryExpression(_ item: CalculationRecord) {
        heldEntry = false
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

    // A scroll view or ViewThatFits can expose a separate static text element
    // even when the display itself already reports a masked value. Apply the
    // label to the text that draws each copy, including the previous expression.
    private func readoutText(_ value: String, size: CGFloat) -> some View {
        Text(verbatim: value)
            .font(.system(size: size, design: .rounded)).fixedSize()
            .accessibilityLabel(concealReadout ? Text("Number entered") : Text(verbatim: value))
    }

    private func calculatorDisplay(width: CGFloat, compact: Bool, landscape: Bool, basicSize: CGFloat = 50) -> some View {
        let previous = (didEvaluate || calculationError != nil) && expression != displayValue ? expression : ""
        let typeSize: CGFloat = scientific ? (compact ? 42 : 48) : basicSize
        let readout = landscape ? (compact ? CGFloat(34) : 48) : textSize.isAccessibilitySize ? scaledDisplaySize : typeSize
        let small = landscape ? CGFloat(27) : min(readout, max(34, scaledDisplaySize * 34 / 52))
        let subSize: CGFloat = landscape ? 16 : scientific ? (compact ? 18 : 22) : max(21, basicSize * 0.39)
        let menu = showingMode ? modeFrame : CGRect.null
        let rtl = layoutDirection == .rightToLeft
        return VStack(alignment: .trailing, spacing: landscape || compact ? 2 : 5) {
            if !previous.isEmpty && !(landscape && compact) {
                ScrollView(.horizontal) {
                    readoutText(previous, size: subSize).monospacedDigit()
                        .foregroundStyle(contrast == .increased ? ink : Calc84Palette.color(.muted, theme: theme))
                        .frame(minWidth: width, alignment: .trailing)
                }.defaultScrollAnchor(.trailing).fixedSize(horizontal: false, vertical: true)
                    // Reserve the line so neither the answer nor the keys jump.
                    .opacity(showingMode ? 0 : 1)
                    .accessibilityHidden(concealReadout || showingMode)
            }
            primaryDisplay(width: width, displaySize: readout, smallSize: small)
                // The Scientific readout sits higher than Basic. Move an
                // overlapping answer beside the panel only if it fits in full.
                // Keep the editor, its selection and its layout intact.
                .visualEffect { effect, proxy in
                    let line = proxy.frame(in: .global)
                    let overlaps = menu.intersects(line)
                    let shift = overlaps ? (rtl ? menu.maxX + 12 - line.minX : menu.minX - 12 - line.maxX) : 0
                    let fits = !overlaps || line.width + abs(shift) <= width
                    return effect.offset(x: fits ? shift : 0).opacity(fits ? 1 : 0)
                }
        }.frame(width: width, alignment: .trailing)
    }

    private func primaryDisplay(width: CGFloat, displaySize: CGFloat, smallSize: CGFloat) -> some View {
        Group {
            if checkingEmptyEntry {
                // Only setup or recovery starts from a blank display.
                ProgressView().tint(ink)
                    .frame(height: ceil(entryFont(size: displaySize).lineHeight) + 2)
            } else if let calculationError {
                Label(calculationError, systemImage: "exclamationmark.circle.fill")
                    .font(.title2.weight(.semibold)).multilineTextAlignment(.trailing)
                    .foregroundStyle(Calc84Palette.warning(theme: theme))
                    .fixedSize(horizontal: false, vertical: true)
            } else if isEditingEntry {
                let largeFont = entryFont(size: displaySize)
                let largeWidth = (expression as NSString).size(withAttributes: [.font: largeFont]).width
                let font = largeWidth + 2 <= width ? largeFont : entryFont(size: smallSize)
                CalculatorEntryView(expression: expression, width: width, font: font, ink: UIColor(ink), range: selection,
                                    concealed: concealReadout, selection: editableSelection)
                    .frame(width: width, height: ceil(font.lineHeight) + 2)
            } else {
                ViewThatFits(in: .horizontal) {
                    readoutText(displayValue, size: displaySize)
                    ScrollViewReader { reader in
                        ScrollView(.horizontal) {
                            HStack(spacing: 0) {
                                readoutText(displayValue, size: smallSize)
                                Color.clear.frame(width: 1).id("resultEnd")
                            }
                        }.defaultScrollAnchor(.trailing)
                            .onChange(of: displayValue) { _, _ in reader.scrollTo("resultEnd", anchor: .trailing) }
                    }.fixedSize(horizontal: false, vertical: true)
                }.monospacedDigit()
            }
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel("Calculator display")
            .accessibilityValue(checkingEmptyEntry ? String(localized: "Working") :
                calculationError ?? (concealReadout ? "Number entered" : displayValue))
            .accessibilityActions {
                if isEditingEntry {
                    Button("Move caret left") { moveCaret(forward: false) }
                    Button("Move caret right") { moveCaret(forward: true) }
                }
            }
            .accessibilityHidden(showingMode)
    }

    private func entryFont(size: CGFloat) -> UIFont {
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        return UIFont(descriptor: font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor, size: size)
    }

    private func moveCaret(forward: Bool) {
        unlockRequest = nil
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
        } else if concealReadout {
            UIAccessibility.post(notification: .announcement, argument: "Position \(offset) of \(text.length)")
        } else {
            let previous = text.rangeOfComposedCharacterSequence(at: offset - 1)
            UIAccessibility.post(notification: .announcement, argument: "After \(text.substring(with: previous)), position \(offset) of \(text.length)")
        }
    }

    private func replaceEntry(_ range: NSRange, with replacement: String) {
        if range.location == 0, range.length == expression.utf16.count { heldEntry = false }
        expression = (expression as NSString).replacingCharacters(in: range, with: replacement)
        if entrySelection != nil {
            entrySelection = expression.isEmpty ? nil : NSRange(location: range.location + replacement.utf16.count, length: 0)
        }
    }

    private func toolbarButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: { unlockRequest = nil; action() }) {
            Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle())
                .dynamicTypeSize(.xSmall ... .xxxLarge)
        }.accessibilityLabel(title)
            .modifier(CalculatorToolbarSurface(shape: Circle(), ink: ink, fill: functionFill))
            .accessibilityHidden(showingMode)
    }
    @ViewBuilder private func key(_ value: String, side: CGFloat, height: CGFloat) -> some View {
        if value == "=" && !showingMode {
            // On both pads one control owns the entire press. A recognized
            // hold cancels tracking so lifting cannot calculate or cancel it.
            CalculatorEqualsButton(evaluate: { press("=") }, hold: unlockLibrary,
                                   emergency: (doubleEquals || EmergencyAccess.blocked) ? emergencyAction : nil,
                                   highlight: UIColor(operatorInk))
                .frame(width: side, height: height)
                .background(operatorFill, in: Capsule())
                .overlay {
                    keyLabel("=", side: side, height: height)
                        .foregroundStyle(operatorInk)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
        } else { keyFace(value, side: side, height: height) }
    }

    private func keyFill(_ value: String) -> Color {
        if ["÷", "×", "−", "+", "="].contains(value) { return operatorFill }
        let utility = ["⌫", "AC", "%"].contains(value)
        return utility ? ink.opacity(contrast == .increased ? 0.36 : 0.28) : functionFill
    }

    private func keyLabel(_ value: String, side: CGFloat, height: CGFloat) -> some View {
        let symbol = ["÷": "divide", "×": "multiply", "−": "minus", "+": "plus", "=": "equal",
                      "⌫": "delete.left", "+/−": "plus.forwardslash.minus", "%": "percent"][value]
        let size = scientific ? min(40, height * 0.43, side * 0.44)
            : min(side > height ? 38 : 25, height * 0.43)
        return Group {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: size * (value == "⌫" ? 0.83 : 0.94), weight: value == "⌫" ? .light : .regular))
            } else {
                Text(verbatim: value)
                    .font(.system(size: size, weight: contrast == .increased ? .medium : .regular, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(width: side, height: height)
        .overlay(Capsule().strokeBorder(ink.opacity(contrast == .increased ? 0.5 : 0.16), lineWidth: 0.8))
        .contentShape(Rectangle())
    }

    @ViewBuilder private func keyFace(_ value: String, side: CGFloat, height: CGFloat) -> some View {
        let operation = ["÷", "×", "−", "+", "="].contains(value)
        let face = keyLabel(value, side: side, height: height)
            .foregroundStyle(operation ? operatorInk : ink)
            .background(keyFill(value), in: Capsule())
        // The keypad remains visible beneath the menu. Removing its actions
        // also removes the hold gesture and UIKit Equals from focus traversal.
        if showingMode {
            face.accessibilityHidden(true).transition(.identity)
        } else {
            Button { press(value) } label: { face }
                .accessibilityLabel(value == "⌫" && entrySelection != nil ? "Delete at caret" : label(for: value))
                .accessibilityValue(value == "⌫" && selection.length > 0 ? "\(selection.length) characters selected" : "")
                .transition(.identity)
        }
    }

    private func finishPair(discard: Bool = false) {
        pair.cancel()
        commitTask?.cancel()
        commitTask = nil
        if !discard, scenePhase == .active, let pendingRecord { commit(pendingRecord) }
        pendingRecord = nil
    }

    private func commit(_ record: CalculationRecord) {
        history.insert(record, at: 0)
        history = Array(history.prefix(30))
        CalculatorActivity.shared.completed(record)
    }

    private func emergencyAction() {
        guard EmergencyAccess.enabled, scenePhase == .active, !access, !showingMode, quickCamera == nil else { return }
        finishPair(discard: true)
        vault.toggleEmergencyBlock()
    }

    private func unlockLibrary() {
        guard !showingMode, quickCamera == nil else { return }
        finishPair()
        guard directCodeEntry, !didEvaluate, expression.isEmpty || VaultCode.isDirectEntry(expression, evaluated: didEvaluate),
              scenePhase == .active, !access else { return }
        let code = expression
        // Keep an unsuccessful numeric hold indistinguishable from an ordinary
        // entry. Keep it out of History and external surfaces even when blocked.
        if !code.isEmpty { heldEntry = true }
        guard !EmergencyAccess.blocked, unlockRequest == nil, !vault.busy,
              code.isEmpty || VaultCode.valid(code) else { return }
        let ticket = vault.generation
        let request = UUID()
        unlockRequest = request
        Task {
            defer { if unlockRequest == request { unlockRequest = nil } }
            let stillCurrent: @MainActor () -> Bool = { [self] in
                unlockRequest == request && ticket == vault.generation && scenePhase == .active &&
                    !showingHistory && !showingSettings && !showingMode && quickCamera == nil && !access &&
                    expression == code && directCodeEntry && !didEvaluate && !EmergencyAccess.blocked
            }
            guard stillCurrent() else { return }
            if await vault.enter(code: code, whileCurrent: stillCurrent) {
                guard ticket == vault.generation else { return }
                guard stillCurrent() else {
                    vault.lock(forBackground: true); return
                }
                expression = ""; result = "0"; didEvaluate = false; directCodeEntry = true; calculationError = nil
                entrySelection = nil
                heldEntry = false; heldMemory = false; concealedResult = false
                memory = nil
                second = false
                // Authentication stays unchanged; only the successful reveal skips the modal slide.
                var reveal = Transaction(animation: nil)
                reveal.disablesAnimations = true
                withTransaction(reveal) {
                    presentedGeneration = ticket
                    access = true
                }
            }
        }
    }
    private func transformEntry(_ key: String) {
        let text = didEvaluate ? result : expression
        let range = didEvaluate ? NSRange(location: text.utf16.count, length: 0) : selection
        let ns = text as NSString
        let selected = range.length > 0
        let operand = selected ? "(" + ns.substring(with: range) + ")" : ns.substring(to: range.location)
        let transformed = Calculator.applying(key, to: operand)
        let prefix = selected ? ns.substring(to: range.location) : ""
        let next = prefix + transformed + ns.substring(from: NSMaxRange(range))
        guard next.count <= 256 else { return }
        expression = next
        directCodeEntry = false
        didEvaluate = false
        if entrySelection != nil {
            entrySelection = NSRange(location: (prefix + transformed).utf16.count, length: 0)
        }
    }

    private func storeInMemory(subtract: Bool) {
        do {
            let value = try Calculator.evaluate(Calculator.closingGroups(displayValue), degrees: degrees)
            let total = (memory ?? 0) + (subtract ? -value : value)
            guard total.isFinite else { throw CalculationError.nonFinite }
            memory = total
            heldMemory = heldMemory || heldEntry
            directCodeEntry = false
            UIAccessibility.post(notification: .announcement, argument: "Memory updated")
        } catch {
            calculationError = error.localizedDescription
            didEvaluate = false
            UIAccessibility.post(notification: .announcement, argument: error.localizedDescription)
        }
    }

    private func insertValue(_ token: String, fromHeldMemory: Bool = false) {
        if didEvaluate {
            heldEntry = false
            expression = ""
            didEvaluate = false
            entrySelection = nil
        }
        let before = (expression as NSString).substring(to: selection.location)
        let afterNumber = before.last.map { $0.isNumber || ")!%πe".contains($0) } ?? false
        let prefix = afterNumber && selection.length == 0 ? "×" : ""
        guard expression.count + prefix.count + token.count <= 256 else { return }
        directCodeEntry = false
        replaceEntry(selection, with: prefix + token)
        if fromHeldMemory { heldEntry = true }
    }

    private func press(_ value: String) {
        guard scenePhase == .active, !access, !showingMode, quickCamera == nil else { return }
        // An edit followed by AC must not revive an earlier in-flight hold.
        unlockRequest = nil
        if value == "=", EmergencyAccess.enabled {
            if pair.tap(at: ProcessInfo.processInfo.systemUptime) {
                emergencyAction()
                return
            }
            // The previous tap has aged out, even if its task has not yet resumed.
            commitTask?.cancel()
            if let pendingRecord { commit(pendingRecord); self.pendingRecord = nil }
            // On a cleared display, the first tap and a trailing third tap
            // must not flash or announce an invalid-expression error.
            if expression.isEmpty { return }
        } else { finishPair() }
        if value == "2nd" { second.toggle(); return }
        if value == "DEG" || value == "RAD" { degrees.toggle(); return }
        calculationError = nil
        switch value {
        case "AC":
            heldEntry = false
            expression = ""; result = "0"; didEvaluate = false; directCodeEntry = true; entrySelection = nil
        case "C":
            expression = Calculator.clearEntry(expression)
            result = "0"; didEvaluate = false; entrySelection = nil
            if expression.isEmpty { directCodeEntry = true; heldEntry = false }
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
        case "mc": memory = nil; heldMemory = false
        case "m+", "m−": storeInMemory(subtract: value == "m−")
        case "mr":
            let recalled = Calculator.display(memory ?? 0)
            insertValue(recalled.hasPrefix("-") ? "(" + recalled + ")" : recalled, fromHeldMemory: heldMemory)
        case "Rand": insertValue(Calculator.display(Double.random(in: 0..<1)))
        case "π", "e", "(": insertValue(value)
        case "EE":
            let source = didEvaluate ? result : expression
            guard source.count < 248, source.last?.isNumber == true else { return }
            if didEvaluate { expression = result; didEvaluate = false; entrySelection = nil }
            directCodeEntry = false
            replaceEntry(selection, with: "E")
        case "square", "cube", "factorial", "exp", "ten", "two", "reciprocal", "root", "logbase",
             "reversepower", "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh",
             "asinh", "acosh", "atanh", "sqrt", "cbrt", "ln", "log", "binarylog":
            transformEntry(value)
        case "=":
            if !didEvaluate { concealedResult = concealReadout }
            directCodeEntry = false
            do {
                let complete = Calculator.closingGroups(expression)
                result = Calculator.display(try Calculator.evaluate(complete, degrees: degrees))
                expression = complete
                if !heldEntry, CompletedMath.isOperation(expression) {
                    let record = CalculationRecord(expression: expression, result: result, degrees: degrees, scientific: scientific)
                    if EmergencyAccess.enabled {
                        // Display ordinary math immediately. Only commit after excluding a gesture.
                        pendingRecord = record
                        commitTask = Task { @MainActor in
                            try? await Task.sleep(for: .seconds(EqualsPair.interval))
                            guard !Task.isCancelled, pendingRecord?.id == record.id else { return }
                            finishPair()
                        }
                    } else { commit(record) }
                }
                didEvaluate = true; entrySelection = nil
            }
            catch {
                calculationError = error.localizedDescription; didEvaluate = false
                UIAccessibility.post(notification: .announcement, argument: error.localizedDescription)
            }
        case "+/−":
            guard !expression.isEmpty, didEvaluate || expression.count < 252 else { return }
            directCodeEntry = false
            expression = Calculator.toggleSign(didEvaluate ? result : expression); didEvaluate = false; entrySelection = nil
        default:
            guard Calculator.canInsertKey(in: expression, replacing: selection, evaluated: didEvaluate) else { return }
            if didEvaluate {
                let continuesResult = ["+", "−", "×", "÷", "^", "%"].contains(value)
                if !continuesResult { heldEntry = false }
                expression = continuesResult ? result : ""
                directCodeEntry = !continuesResult
                didEvaluate = false
            }
            // A memory operation or failed Equals can leave the display empty.
            // Only the first typed digit of a fresh entry can restart eligibility.
            directCodeEntry = (expression.isEmpty || directCodeEntry) && value.count == 1 && "0123456789".contains(value)
            replaceEntry(selection, with: value)
        }
    }

    private func label(for key: String) -> String {
        ["⌫": "Delete last character", "AC": "Clear all", "C": "Clear current entry", "+/−": "Change sign",
         "÷": "Divide", "×": "Multiply", "−": "Subtract", "+": "Add", "=": "Equals",
         "%": "Percent"][key] ?? key
    }
}

private struct CalculatorToolbarSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let ink: Color
    let fill: Color
    var interactive = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content.background(fill, in: shape)
                .overlay(shape.strokeBorder(ink.opacity(contrast == .increased ? 0.5 : 0.18), lineWidth: 1)
                    .allowsHitTesting(false))
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(ink.opacity(0.18), lineWidth: 1).allowsHitTesting(false))
        }
    }
}

// A recognized long press cancels the button tracking before it can send touchUpInside.
// A short tap follows UIButton's ordinary activation path, including VoiceOver.
private struct CalculatorEqualsButton: UIViewRepresentable {
    let evaluate: () -> Void
    let hold: () -> Void
    let emergency: (() -> Void)?
    let highlight: UIColor

    final class Key: UIButton {
        var evaluate: (() -> Void)?
        var hold: (() -> Void)?
        var emergency: (() -> Void)?
        var highlight = UIColor.label
        override var isHighlighted: Bool {
            didSet { backgroundColor = isHighlighted ? highlight.withAlphaComponent(0.16) : .clear }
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
        key.addTarget(key, action: #selector(Key.calculate), for: .touchUpInside)
        let recognizer = UILongPressGestureRecognizer(target: key, action: #selector(Key.longPress(_:)))
        recognizer.minimumPressDuration = 0.5
        recognizer.allowableMovement = 10
        recognizer.cancelsTouchesInView = true
        key.addGestureRecognizer(recognizer)
        return key
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Key, context: Context) -> CGSize? {
        // The symbol is a SwiftUI overlay. The titleless button must track
        // the full key frame when Scientific, Basic or rotation resizes it.
        guard let width = proposal.width, let height = proposal.height,
              width.isFinite, height.isFinite else { return nil }
        return CGSize(width: width, height: height)
    }

    func updateUIView(_ key: Key, context: Context) {
        key.evaluate = evaluate
        key.hold = hold
        key.emergency = emergency
        key.highlight = highlight
        // Setup and Settings can change the preference while UIKit keeps the
        // same button. Refresh the rotor only when the action list changes.
        guard key.accessibilityCustomActions?.count != (emergency == nil ? 1 : 2) else { return }
        var actions = [
            UIAccessibilityCustomAction(name: String(localized: "Hold Equals")) { [weak key] _ in
                guard let action = key?.hold else { return false }
                action()
                return true
            }
        ]
        if emergency != nil {
            actions.append(UIAccessibilityCustomAction(name: String(localized: "Double Equals")) { [weak key] _ in
                guard EmergencyAccess.enabled, let action = key?.emergency else { return false }
                action()
                return true
            })
        }
        key.accessibilityCustomActions = actions
    }
}

private struct CalculatorEntryView: UIViewRepresentable {
    let expression: String
    let width: CGFloat
    let font: UIFont
    let ink: UIColor
    let range: NSRange
    let concealed: Bool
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

        // The editable UIKit view participates in native selection. Its
        // default accessibility value is the unmodified text.
        view.accessibilityValue = concealed
            ? String(localized: "Number entered") : nil
        let textChanged = view.text != expression
        if textChanged {
            coordinator.preserveNumberSelection = false
            view.text = expression
        }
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
        var preserveNumberSelection = false

        init(selection: Binding<NSRange?>) { self.selection = selection }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // UIKit may claim the second touch for its own text-selection recognizer.
            // Observe that touch before recognition, then use the same selection path
            // whether UIKit or the calculator finishes recognizing the double tap.
            if touch.tapCount == 1 { preserveNumberSelection = false }
            if touch.tapCount == 2, let tap = gestureRecognizer as? UITapGestureRecognizer,
               tap.numberOfTapsRequired == 2, let view = tap.view as? UITextView {
                DispatchQueue.main.async { [weak self, weak view] in
                    if let view { self?.selectDigits(in: view) }
                }
            }
            return true
        }

        @objc func selectNumber(_ tap: UITapGestureRecognizer) {
            if let view = tap.view as? UITextView { selectDigits(in: view) }
        }

        private func selectDigits(in view: UITextView) {
            guard view.window != nil, let original = view.text,
                  !original.isEmpty, original.utf8.allSatisfy({ (48...57).contains($0) }) else { return }
            // Double-tap anywhere in a single-number display. A changing font or
            // horizontal scroll can make firstRect(for:) stale during hit testing.
            let range = NSRange(location: 0, length: original.utf16.count)
            preserveNumberSelection = true
            selection.wrappedValue = range
            view.becomeFirstResponder()
            view.selectedRange = range
            // UIKit can complete its own tap recognition after our recognizer.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, self.preserveNumberSelection, let view,
                      view.window != nil, view.text == original else { return }
                if view.selectedRange != range { view.selectedRange = range }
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
                guard let self, !self.preserveNumberSelection, let view, view.window != nil,
                      view.text == original, view.selectedRange.length == 0 else { return }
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
            // UIKit can collapse a selection as its edit menu dismisses on a
            // keypad tap. The keypad still needs the selected range to replace it.
            if preserveNumberSelection, range.length != textView.text.utf16.count { return }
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
