import SwiftUI
import SwiftData
import UIKit

/// One rounded field, as on the website. The chip shows what will be created ("Task · Tomorrow · 6:00 PM")
/// before saving; details can be added afterwards by opening the item.
struct QuickCapture: View {
    @Environment(\.orbitAccent) private var accent
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Query(sort: \TaskList.sortOrder) private var lists: [TaskList]
    /// The day being viewed (Calendar); nil means today.
    var initialDate: Date? = nil
    /// Adding from Lists: the item lands in this list, undated unless the text names a day.
    var listID: UUID? = nil
    var fromList = false
    var initialText = ""
    var habitsOnly = false
    /// What was saved; nil for a note.
    var onSaved: (QuickAddResult?) -> Void = { _ in }
    @State private var text = ""
    @State private var scheduled = true
    @State private var editedTime = false
    @State private var hasTime = false
    @State private var time = Date.now
    @State private var editedDay = false
    @State private var ready = false
    @State private var populated = false
    @State private var selectedDay = Date.now
    @State private var selectedListID: UUID?
    @State private var error: String?
    @State private var confirmConflict = false
    @State private var conflictTitles: [String] = []
    @State private var keepAddingAfterConflict = false
    @State private var addedCount = 0
    @State private var focused = false

    private var defaultDay: DefaultDay {
        scheduled ? .day(PlannerLogic.dayKey(selectedDay)) : .undated
    }
    private var result: QuickAddResult {
        var parsed = QuickAdd.parse(text, defaultDay: defaultDay)
        if habitsOnly { parsed.kind = .habit; parsed.schedule = parsed.schedule ?? QuickAdd.habitSchedule(parsed.repeats) }
        if editedDay && parsed.kind == .task { parsed.date = scheduled ? PlannerLogic.dayKey(selectedDay) : nil; parsed.someday = false }
        if editedTime { parsed.time = hasTime ? Calendar.current.component(.hour, from: time) * 60 + Calendar.current.component(.minute, from: time) : nil }
        return parsed.keptWhole(in: selectedListID)
    }
    private var isNote: Bool { NoteRules.isNote(text) }
    private var preview: String {
        if isNote { return "Note · " + (contextListName ?? "Notes") }
        var value = SomedayRules.chip(QuickAdd.describe(result), for: result)
        if !value.isEmpty, result.kind == .task, !result.someday, result.list == nil, let name = contextListName { value += " · " + name }
        else if !value.isEmpty, selectedListID == nil, let suggested = CategorySuggestion.suggest(for: result, in: context) { value += " · " + suggested.name }
        // "Rule @office · Shows on Office day": the task's @tag has a rule, which decides when it shows.
        if !value.isEmpty, result.kind == .task, result.title.contains("@") {
            let rule = SomedayRules.ruleChip(for: result.title, rules: SomedayRules.rules)
            if !rule.isEmpty { value += " · " + rule }
        }
        return value
    }
    private var contextListName: String? {
        if selectedListID == TodayRules.somedayID && result.date != nil { return nil }
        return selectedListID == TodayRules.somedayID ? "Someday" : lists.first { $0.id == selectedListID }?.name
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CGFloat(DesignTokens.spaceM)) {
                    Eyebrow(text: "Quick add")
                    HStack(spacing: 10) {
                        Image(systemName: "plus").font(.system(size: 18, weight: .medium)).foregroundStyle(.secondary)
                        CaptureTextField(text: $text, focused: $focused) { save(keepAdding: !CaptureSettings.returnCloses) }
                            .onChange(of: text) { old, new in
                                if !NoteRules.isNote(new), let expanded = CaptureRules.expandingLastWord(new, previous: old) { text = expanded }
                            }
                        DictationButton(text: $text)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 52)
                    .background(DayTheme.canvas(scheme), in: RoundedRectangle(cornerRadius: CGFloat(DesignTokens.radiusInput), style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: CGFloat(DesignTokens.radiusInput), style: .continuous)
                        .strokeBorder(focused ? accent.text : Color.orbitLine, lineWidth: focused ? 2 : 1))
                    PreviewChip(text: preview, identifier: "quick-add-preview").frame(minHeight: 34, alignment: .leading)
                    if fromList { Toggle("Choose a day", isOn: $scheduled) }
                    if scheduled {
                        DatePicker("Day", selection: $selectedDay, displayedComponents: .date)
                            .accessibilityIdentifier("quick-add-day")
                    }
                    Toggle(result.kind == .habit ? "Reminder time" : "Time", isOn: $hasTime).onChange(of: hasTime) { _, _ in editedTime = true }
                    if hasTime {
                        DatePicker("Time", selection: Binding(get: { time }, set: { time = $0; editedTime = true }), displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel).accessibilityIdentifier("quick-add-time")
                    }
                    if initialDate == nil && !habitsOnly {
                    Picker("Category", selection: $selectedListID) {
                        Text("No category").tag(nil as UUID?)
                        Text("Someday").tag(Optional(TodayRules.somedayID))
                        ForEach(lists.filter(\.isUserCategory)) { list in
                            Text(list.name).tag(Optional(list.id))
                        }
                    }
                    .pickerStyle(.menu)
                    }
                    Text(CaptureSettings.returnCloses ? "Return adds this item. Long text becomes a note."
                         : "Return adds this item and starts another; Return on an empty line closes the keyboard. Long text becomes a note.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("You can also type a day: “Call dentist tomorrow at 9am”.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(CGFloat(DesignTokens.screenPadding))
            }
            .background(Color.orbitSurface)
            .tint(accent.fill).navigationTitle(isNote ? "New note" : result.kind == .habit ? "New habit" : "New task").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(addedCount == 0 ? "Cancel" : "Done") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(result.title.isEmpty && !isNote) }
                }
                .confirmationDialog("This time overlaps another plan", isPresented: $confirmConflict, titleVisibility: .visible) {
                    Button("Save Anyway") { save(allowConflict: true, keepAdding: keepAddingAfterConflict) }; Button("Change Time", role: .cancel) {}
                } message: { Text(conflictTitles.joined(separator: ", ")) }
                .onChange(of: selectedDay) { _, _ in if ready { editedDay = true } }
                .onChange(of: selectedListID) { _, id in if id == TodayRules.somedayID { scheduled = false } }
                .onChange(of: scheduled) { _, on in if on && selectedListID == TodayRules.somedayID { selectedListID = nil } }
                .onAppear { guard !populated else { return }; populated = true
                    NotificationCenter.default.post(name: Notification.Name("orbitCaptureSubmitted"), object: nil); text = initialText; selectedDay = QuickAdd.captureDay(initialDate: initialDate); scheduled = !fromList || initialDate != nil; selectedListID = listID;
                    let parsed = QuickAdd.parse(initialText)
                    hasTime = parsed.time != nil
                    // "gym tomorrow": the day below agrees with the text.
                    if let typed = QuickAdd.parse(initialText, defaultDay: .undated).date.flatMap({ QuickAdd.start(of: $0, time: nil) }) { selectedDay = typed; scheduled = true }
                    if let minutes = parsed.time { time = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now }
                    focused = true; Task { await Task.yield(); ready = true; editedTime = false } }.modifier(MutationErrorModifier(error: $error))
        }
        .presentationDetents([.medium, .large])
    }

    private func save(allowConflict: Bool = false, keepAdding: Bool = false) {
        let result = self.result
        // Return on an empty field means the person is done adding.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { focused = false; return }
        if isNote {
            do {
                try QuickAddSaver.saveNote(text, listID: selectedListID, in: context)
                onSaved(nil); addedCount += 1
                if keepAdding { text = ""; focused = true } else { dismiss() }
            } catch { context.rollback(); self.error = error.localizedDescription }
            return
        }
        guard !result.title.isEmpty else { return }
        NotificationCenter.default.post(name: Notification.Name("orbitCaptureSubmitted"), object: nil)
        do {
            if !allowConflict, result.kind == .task, result.time != nil, let start = result.date.flatMap({ QuickAdd.start(of: $0, time: result.time) }) {
                conflictTitles = CalendarBridge.shared.conflictTitles(start: start, duration: result.duration ?? 60, excluding: nil, tasks: try context.fetch(FetchDescriptor<PlannerTask>()))
                if !conflictTitles.isEmpty { keepAddingAfterConflict = keepAdding; confirmConflict = true; return }
            }
            try QuickAddSaver.save(result, listID: selectedListID, in: context)
            Task {
                // The first item with a time is the moment to ask about notifications.
                if result.time != nil { _ = await NotificationScheduler.shared.requestIfUndecided() }
                try? await refreshReminders(context)
            }
            onSaved(result)
            addedCount += 1
            if keepAdding {
                text = ""
                focused = true
            } else {
                dismiss()
            }
        } catch { context.rollback(); self.error = error.localizedDescription }
    }
}

/// A capture field that grows with what is typed, then scrolls. Return submits instead of adding a line
/// (pasted line breaks are kept, which makes the text a note). Keeping the same first responder makes
/// repeated entry work for both the software keyboard and a hardware Return key. Autocorrect,
/// capitalisation and spelling follow the system keyboard settings.
struct CaptureTextField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var identifier = "task-title-input"
    var placeholder = "What do you need to do?"
    var minimumHeight: CGFloat = 0
    /// Grows up to this many lines, then scrolls. 0 grows without limit, so the page around it scrolls
    /// instead (a note's text: the title and details scroll away with it).
    var maximumLines = 6
    var allowsNewlines = false
    var onPasteImage: ((UIImage) -> Void)? = nil
    var textStyle: UIFont.TextStyle = .title3
    var bold = false
    /// Web and email addresses in the text show as links; a tap opens them (note text).
    var detectsLinks = false
    var onSubmit: () -> Void

    func makeUIView(context: Context) -> Input {
        let field = Input()
        field.placeholder = placeholder
        field.accessibilityIdentifier = identifier
        field.accessibilityLabel = placeholder
        field.apply(textStyle, bold: bold)
        field.adjustsFontForContentSizeCategory = true
        field.backgroundColor = .clear
        field.autocapitalizationType = .sentences
        field.autocorrectionType = .default
        field.spellCheckingType = .default
        field.returnKeyType = allowsNewlines ? .default : .next
        field.isScrollEnabled = false
        field.textContainerInset = UIEdgeInsets(top: 11, left: 0, bottom: 11, right: 0)
        field.textContainer.lineFragmentPadding = 0
        field.delegate = context.coordinator
        field.detectsLinks = detectsLinks
        // The title and text of a note share one keyboard bar, so moving between them never changes the keyboard.
        if identifier == "note-body" { field.configureNoteToolbar(); Input.noteBody = field }
        if identifier == "note-title" { field.configureNoteToolbar(forwardsLists: true) }
        field.textChanged()
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: Input, context: Context) {
        context.coordinator.parent = self
        field.onPasteImage = onPasteImage
        // SwiftUI can echo an older binding while UIKit is still processing typing or autocorrect.
        // Accept deliberate external edits, but never replace an active composition or recent UIKit edit.
        let coordinator = context.coordinator
        if coordinator.clearedOnSubmit {
            coordinator.clearedOnSubmit = false
            // The "" from the save that Return already applied: keep whatever was typed since.
            if text.isEmpty, field.isFirstResponder, !(field.text ?? "").isEmpty {
                DispatchQueue.main.async { coordinator.parent.text = field.text ?? "" }
            }
        } else if field.text != text, field.markedTextRange == nil,
           text.isEmpty || !field.isFirstResponder || !context.coordinator.recentEdits.contains(text) {
            let selection = field.selectedRange
            // A caret at the end stays at the end (an abbreviation that expanded as you typed).
            let atEnd = selection.location >= ((field.text ?? "") as NSString).length
            field.text = text
            let length = (text as NSString).length
            field.selectedRange = NSRange(location: atEnd ? length : min(selection.location, length), length: 0)
            field.textChanged()
        }
        // A capture that becomes a note switches to body text, and Return then starts a new line.
        if field.textStyle != textStyle || field.bold != bold { field.apply(textStyle, bold: bold) }
        let returnKey: UIReturnKeyType = allowsNewlines ? .default : .next
        if field.returnKeyType != returnKey {
            field.returnKeyType = returnKey
            if field.isFirstResponder { field.reloadInputViews() }
        }
        field.wantsFocus = focused
        if focused && !field.isFirstResponder { Input.focusRequest = field }
        field.scheduleFocusUpdate()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Input, context: Context) -> CGSize? {
        let width = proposal.width ?? 200
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let lineHeight = uiView.font?.lineHeight ?? 24
        let limit = maximumLines <= 0 ? CGFloat.greatestFiniteMagnitude
            : lineHeight * CGFloat(maximumLines) + uiView.textContainerInset.top + uiView.textContainerInset.bottom
        let scrolls = fitting > limit
        if uiView.isScrollEnabled != scrolls { uiView.isScrollEnabled = scrolls }
        return CGSize(width: width, height: max(minimumHeight, min(fitting, limit)))
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Input: UITextView {
        var wantsFocus = false
        private(set) var textStyle: UIFont.TextStyle = .title3
        private(set) var bold = false
        func apply(_ style: UIFont.TextStyle, bold: Bool) {
            textStyle = style; self.bold = bold
            let font = UIFont.preferredFont(forTextStyle: style)
            self.font = bold ? UIFont(descriptor: font.fontDescriptor.withSymbolicTraits(.traitBold) ?? font.fontDescriptor, size: 0) : font
            textChanged()
        }
        var noteLists = false
        private var boxTap: UITapGestureRecognizer?
        /// Lets the box tap work alongside the text view's own taps (placing the caret, selecting).
        private final class Alongside: NSObject, UIGestureRecognizerDelegate {
            func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        }
        private static let alongside = Alongside()
        /// The field that most recently asked for focus. A field giving up focus hands it straight over, so
        /// Return in a note's title moves to its text without the keyboard closing and reopening.
        weak static var focusRequest: Input?
        /// The open note's text: list and indent buttons pressed in the title act there.
        weak static var noteBody: Input?
        private var forwardsLists = false
        func configureNoteToolbar(forwardsLists: Bool = false) {
            self.forwardsLists = forwardsLists
            noteLists = !forwardsLists
            if noteLists && boxTap == nil {
                let tap = UITapGestureRecognizer(target: self, action: #selector(tapBox(_:)))
                tap.cancelsTouchesInView = false
                tap.delegate = Input.alongside
                addGestureRecognizer(tap); boxTap = tap
            }
            inputAccessoryView = NoteKeyboardBar(target: self, actions: [
                ("Bullet list", "list.bullet", #selector(bulletNote)),
                ("Numbered list", "list.number", #selector(numberNote)),
                ("Checklist", "checklist", #selector(checkNote)),
                ("Outdent", "decrease.indent", #selector(outdentNote)),
                ("Indent", "increase.indent", #selector(indentNote)),
                ("Undo", "arrow.uturn.backward", #selector(undoNote)),
                ("Redo", "arrow.uturn.forward", #selector(redoNote))
            ], done: #selector(doneNote))
        }
        override var keyCommands: [UIKeyCommand]? {
            guard noteLists else { return super.keyCommands }
            let commands = [UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(indentNote)),
                            UIKeyCommand(input: "\t", modifierFlags: [.shift], action: #selector(outdentNote))]
            commands.forEach { $0.wantsPriorityOverSystemBehavior = true }
            return (super.keyCommands ?? []) + commands
        }
        /// The field list and indent buttons act on: the note's text when pressed in its title.
        private var listEditor: Input {
            guard forwardsLists, let body = Input.noteBody, body.window != nil else { return self }
            if !body.isFirstResponder { Input.focusRequest = body; body.becomeFirstResponder() }
            return body
        }
        @objc private func bulletNote() { listEditor.changeList(false) }
        @objc private func numberNote() { listEditor.changeList(true) }
        @objc private func checkNote() { listEditor.changeList(false, checklist: true) }
        /// A tap on a line's ☐ ticks it (☑), and another tap takes the tick off; Undo takes it back too.
        @objc func tapBox(_ gesture: UITapGestureRecognizer) {
            guard noteLists, gesture.state == .ended else { return }
            let point = gesture.location(in: self)
            guard let range = characterRange(at: point) else { return }
            let tapped = offset(from: beginningOfDocument, to: range.start)
            let text = self.text ?? ""
            // The box itself, or the space just after it.
            guard let at = [tapped, tapped - 1].first(where: { NoteRules.isBox(text, at: $0) }), let toggled = NoteRules.toggledBox(text, at: at) else { return }
            let flipped = (toggled as NSString).substring(with: NSRange(location: at, length: 1))
            replaceNote(NSRange(location: at, length: 1), with: flipped)
            selectedRange = NSRange(location: at + 2, length: 0)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        /// Starts (or ends) a list on the selected lines. The marker goes at the start of each line and the
        /// caret keeps its place in the text: after the marker when it was at the start of the line.
        fileprivate func changeList(_ numbered: Bool, checklist: Bool = false) {
            let source = (text ?? "") as NSString
            let selection = selectedRange
            var range = source.lineRange(for: selection)
            // Leave the line break alone, so the caret stays on this line.
            if range.length > 0, source.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
            let lines = source.substring(with: range).components(separatedBy: "\n")
            let pattern = checklist ? #"^[ \t]*[☐☑] "# : numbered ? #"^[ \t]*\d+\. "# : #"^[ \t]*• "#
            let remove = lines.filter { !$0.isEmpty }.allSatisfy { $0.range(of: pattern, options: .regularExpression) != nil }
                && lines.contains { !$0.isEmpty }
            // Numbering carries on from a numbered line just above.
            var number = 1
            if numbered, range.location > 0 {
                let previous = source.substring(with: source.lineRange(for: NSRange(location: range.location - 1, length: 0)))
                if let match = previous.range(of: #"^[ \t]*\d+(?=\. )"#, options: .regularExpression),
                   let value = Int(previous[match].trimmingCharacters(in: .whitespaces)) { number = value + 1 }
            }
            let marker = #"^(?:•|-|☐|☑|\d+\.) "#
            var firstLine: (indent: Int, old: Int, new: Int) = (0, 0, 0)
            let value = lines.enumerated().map { index, line -> String in
                if line.isEmpty && lines.count > 1 { return line }
                let indent = String(line.prefix { $0 == " " || $0 == "\t" })
                let rest = String(line.dropFirst(indent.count))
                let oldMarker = rest.range(of: marker, options: .regularExpression).map { (String(rest[$0]) as NSString).length } ?? 0
                let content = String((rest as NSString).substring(from: oldMarker))
                let newMarker = remove ? "" : checklist ? NoteRules.unchecked + " " : numbered ? "\(number). " : "• "
                if numbered && !remove { number += 1 }
                if index == 0 { firstLine = ((indent as NSString).length, oldMarker, (newMarker as NSString).length) }
                return indent + newMarker + content
            }.joined(separator: "\n")
            replaceNote(range, with: value)
            if selection.length == 0 && lines.count == 1 {
                let column = selection.location - range.location
                let markerEnd = firstLine.indent + firstLine.old
                let caret = column <= markerEnd ? range.location + firstLine.indent + firstLine.new
                    : selection.location + firstLine.new - firstLine.old
                selectedRange = NSRange(location: min(max(range.location, caret), (self.text as NSString).length), length: 0)
            } else {
                selectedRange = NSRange(location: range.location, length: (value as NSString).length)
            }
        }
        @objc private func indentNote() { listEditor.changeIndent(false) }
        @objc private func outdentNote() { listEditor.changeIndent(true) }
        @objc private func undoNote() { undoManager?.undo() }
        @objc private func redoNote() { undoManager?.redo() }
        @objc private func doneNote() { resignFirstResponder() }
        func replaceNote(_ range: NSRange, with replacement: String) {
            guard let start = position(from: beginningOfDocument, offset: range.location),
                  let end = position(from: start, offset: range.length), let selection = textRange(from: start, to: end) else { return }
            replace(selection, withText: replacement)
            delegate?.textViewDidChange?(self)
        }
        fileprivate func changeIndent(_ outdent: Bool) {
            let source = (text ?? "") as NSString
            let selection = selectedRange
            let end = selection.length > 0 ? selection.location + selection.length - 1 : selection.location
            let first = source.lineRange(for: NSRange(location: selection.location, length: 0)).location
            let last = source.lineRange(for: NSRange(location: end, length: 0))
            let range = NSRange(location: first, length: NSMaxRange(last) - first)
            let old = source.substring(with: range)
            let value = old.components(separatedBy: "\n").enumerated().map { index, line in
                if line.isEmpty && index > 0 { return line }
                if outdent { return line.hasPrefix("    ") ? String(line.dropFirst(4)) : line.hasPrefix("\t") ? String(line.dropFirst()) : line }
                return "    " + line
            }.joined(separator: "\n")
            replaceNote(range, with: value)
            selectedRange = NSRange(location: min(first + (value as NSString).length, (text as NSString).length), length: 0)
        }

        var onPasteImage: ((UIImage) -> Void)?
        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(paste(_:)), onPasteImage != nil, UIPasteboard.general.hasImages { return true }
            return super.canPerformAction(action, withSender: sender)
        }
        override func paste(_ sender: Any?) {
            if let onPasteImage, let image = UIPasteboard.general.image { onPasteImage(image) }
            else { super.paste(sender) }
        }
        private var focusUpdateScheduled = false
        private let placeholderLabel = UILabel()
        var placeholder = "" {
            didSet { placeholderLabel.text = placeholder }
        }

        override init(frame: CGRect, textContainer: NSTextContainer?) {
            super.init(frame: frame, textContainer: textContainer)
            // Undo and redo put the caret after the change instead of highlighting the changed text.
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(placeCaretAfterUndo(_:)), name: name, object: nil)
            }
            placeholderLabel.textColor = .placeholderText
            placeholderLabel.font = .preferredFont(forTextStyle: .title3)
            placeholderLabel.adjustsFontForContentSizeCategory = true
            placeholderLabel.isAccessibilityElement = false
            addSubview(placeholderLabel)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        @objc private func placeCaretAfterUndo(_ notification: Notification) {
            guard isFirstResponder, let manager = notification.object as? UndoManager, manager === undoManager else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.selectedRange.length > 0 else { return }
                self.selectedRange = NSRange(location: NSMaxRange(self.selectedRange), length: 0)
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if !boxes.isEmpty { placeBoxes() }
            placeholderLabel.frame = CGRect(x: textContainerInset.left, y: textContainerInset.top,
                                            width: max(0, bounds.width - textContainerInset.left - textContainerInset.right),
                                            height: font?.lineHeight ?? 24)
        }

        func textChanged() {
            placeholderLabel.font = font
            placeholderLabel.isHidden = !text.isEmpty
            styleLinks()
            styleBoxes()
            invalidateIntrinsicContentSize()
        }

        // MARK: Checklist boxes
        /// The text keeps plain "☐"/"☑" characters (they sync to Mac and Windows as they are). Here the
        /// character is hidden and the app's round tick drawn over it; a ticked line is muted and struck
        /// through. Taps reach the text underneath, where tapBox ticks the box.
        private var boxViews: [BoxTick] = []
        private var boxes: [(at: Int, done: Bool)] = []
        private var boxStyleKey = ""
        func styleBoxes() {
            guard noteLists, markedTextRange == nil else { return }
            let source = (text ?? "") as NSString
            var found: [(at: Int, done: Bool)] = []
            var struck: [NSRange] = []
            var location = 0
            while location < source.length {
                let line = source.lineRange(for: NSRange(location: location, length: 0))
                var at = line.location
                while at < NSMaxRange(line), [32, 9].contains(source.character(at: at)) { at += 1 }
                if NoteRules.isBox(source as String, at: at) {
                    let done = source.substring(with: NSRange(location: at, length: 1)) == NoteRules.checked
                    found.append((at, done))
                    if done {
                        var end = NSMaxRange(line)
                        if end > at + 2, source.character(at: end - 1) == 10 { end -= 1 }
                        if end > at + 2 { struck.append(NSRange(location: at + 2, length: end - at - 2)) }
                    }
                }
                guard NSMaxRange(line) > location else { break }
                location = NSMaxRange(line)
            }
            // Notes without boxes are left alone: no restyling of the whole text on every keystroke.
            if found.isEmpty && boxes.isEmpty && boxStyleKey.isEmpty { return }
            let key = found.isEmpty ? "" : found.map { "\($0.at)\($0.done)" }.joined(separator: ",") + "|" + struck.map { "\($0.location):\($0.length)" }.joined(separator: ",")
            if key != boxStyleKey {
                boxStyleKey = key
                let storage = textStorage, full = NSRange(location: 0, length: storage.length)
                let offset = enclosingScrollView?.contentOffset
                storage.beginEditing()
                storage.addAttribute(.foregroundColor, value: textColor ?? .label, range: full)
                storage.removeAttribute(.strikethroughStyle, range: full)
                storage.removeAttribute(.kern, range: full)
                // The box itself is hidden under a drawn tick; a little extra room after it keeps the tick off the words.
                for box in found {
                    let range = NSRange(location: box.at, length: 1)
                    storage.addAttribute(.foregroundColor, value: UIColor.clear, range: range)
                    storage.addAttribute(.kern, value: 5, range: range)
                }
                for range in struck {
                    storage.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: range)
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
                }
                storage.endEditing()
                if let offset, let scroller = enclosingScrollView, scroller.contentOffset != offset { scroller.contentOffset = offset }
                // New words never pick up a box's or a ticked line's look.
                typingAttributes[.foregroundColor] = textColor ?? .label
                typingAttributes[.strikethroughStyle] = nil
            }
            boxes = found
            placeBoxes()
        }
        private func placeBoxes() {
            while boxViews.count < boxes.count { let tick = BoxTick(); addSubview(tick); boxViews.append(tick) }
            for (index, view) in boxViews.enumerated() {
                guard index < boxes.count, let start = position(from: beginningOfDocument, offset: boxes[index].at),
                      let end = position(from: start, offset: 1), let range = textRange(from: start, to: end) else { view.isHidden = true; continue }
                let rect = firstRect(for: range)
                guard rect.height > 0, rect.origin.x.isFinite else { view.isHidden = true; continue }
                let size = min(21, max(15, (font?.lineHeight ?? 20) * 0.78))
                view.isHidden = false
                // The glyph's rect includes the extra room after it, so the tick lines up with its left edge.
                view.frame = CGRect(x: rect.minX, y: rect.midY - size / 2, width: size, height: size)
                view.set(done: boxes[index].done, color: tintColor)
            }
        }

        // MARK: Links
        private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        private static let linkSchemes: Set<String> = ["http", "https", "mailto"]
        private var linkTap: UITapGestureRecognizer?
        /// Lets the link tap run alongside the text view's own taps (placing the caret).
        private final class LinkTapDelegate: NSObject, UIGestureRecognizerDelegate {
            func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        }
        private let linkTapDelegate = LinkTapDelegate()
        var detectsLinks = false {
            didSet {
                guard detectsLinks != oldValue else { return }
                if detectsLinks {
                    let tap = UITapGestureRecognizer(target: self, action: #selector(openTappedLink(_:)))
                    tap.cancelsTouchesInView = false
                    tap.delegate = linkTapDelegate
                    addGestureRecognizer(tap); linkTap = tap
                    linkTextAttributes = [.foregroundColor: tintColor as Any, .underlineStyle: NSUnderlineStyle.single.rawValue]
                } else if let linkTap { removeGestureRecognizer(linkTap); self.linkTap = nil }
                styleLinks()
            }
        }
        override func tintColorDidChange() {
            super.tintColorDidChange()
            if detectsLinks { linkTextAttributes = [.foregroundColor: tintColor as Any, .underlineStyle: NSUnderlineStyle.single.rawValue] }
        }
        /// Marks every web or email address with a link (only the attribute changes, so the caret stays put).
        func styleLinks() {
            guard detectsLinks, markedTextRange == nil else { return }
            let storage = textStorage, full = NSRange(location: 0, length: storage.length)
            var wanted: [(NSRange, URL)] = []
            Self.linkDetector?.enumerateMatches(in: storage.string, range: full) { match, _, _ in
                guard let match, let url = match.url, Self.linkSchemes.contains(url.scheme?.lowercased() ?? "") else { return }
                wanted.append((match.range, url))
            }
            var current: [(NSRange, URL)] = []
            storage.enumerateAttribute(.link, in: full) { value, range, _ in
                if let url = value as? URL { current.append((range, url)) }
            }
            // Leave the text alone unless the links changed: rewriting it on every key (Return after a
            // link included) made the page scroll to the caret.
            guard wanted.map({ $0.0 }) != current.map({ $0.0 }) || wanted.map({ $0.1 }) != current.map({ $0.1 }) else {
                typingAttributes[.link] = nil
                return
            }
            let offset = enclosingScrollView?.contentOffset
            storage.beginEditing()
            storage.removeAttribute(.link, range: full)
            for (range, url) in wanted { storage.addAttribute(.link, value: url, range: range) }
            storage.endEditing()
            // The page around the note stays where it was.
            if let offset, let scroller = enclosingScrollView, scroller.contentOffset != offset { scroller.contentOffset = offset }
            // Typing right after a link starts plain text, not more link.
            typingAttributes[.link] = nil
        }
        /// The scroll view the note sits in (SwiftUI's ScrollView), not this text view itself.
        /// A text that grows without limit doesn't scroll itself, so the page keeps the caret in view
        /// (above the keyboard) as you type or move it.
        func revealCaret() {
            guard !isScrollEnabled, isFirstResponder, let end = selectedTextRange?.end, let scroller = enclosingScrollView else { return }
            let caret = convert(caretRect(for: end), to: scroller)
            guard caret.origin.y.isFinite, caret.height > 0 else { return }
            scroller.scrollRectToVisible(caret.insetBy(dx: 0, dy: -32), animated: false)
        }
        private var enclosingScrollView: UIScrollView? {
            var view = superview
            while let current = view { if let scroller = current as? UIScrollView { return scroller }; view = current.superview }
            return nil
        }
        @objc private func openTappedLink(_ tap: UITapGestureRecognizer) {
            let point = tap.location(in: self)
            guard let position = closestPosition(to: point) else { return }
            let index = offset(from: beginningOfDocument, to: position)
            for candidate in [index, index - 1] where candidate >= 0 && candidate < textStorage.length {
                var range = NSRange()
                guard let url = textStorage.attribute(.link, at: candidate, effectiveRange: &range) as? URL,
                      let start = self.position(from: beginningOfDocument, offset: range.location),
                      let end = self.position(from: start, offset: range.length),
                      let textRange = self.textRange(from: start, to: end) else { continue }
                // Only a tap on the link's own text opens it.
                guard selectionRects(for: textRange).contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(point) }) else { return }
                UIApplication.shared.open(url)
                return
            }
        }

        // UIKit can synchronously trigger keyboard layout and delegate callbacks here.
        // Wait until SwiftUI has finished updating, and use the latest requested focus.
        func scheduleFocusUpdate() {
            guard !focusUpdateScheduled else { return }
            focusUpdateScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.focusUpdateScheduled = false
                guard self.window != nil else { return }
                if self.wantsFocus && !self.isFirstResponder { self.becomeFirstResponder() }
                else if !self.wantsFocus && self.isFirstResponder {
                    // Another field is taking over: hand focus straight to it, keeping the keyboard up.
                    if let next = Input.focusRequest, next !== self, next.wantsFocus, next.window != nil {
                        next.becomeFirstResponder()
                    } else {
                        self.resignFirstResponder()
                    }
                }
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            scheduleFocusUpdate()
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CaptureTextField
        var recentEdits: [String] = []
        /// Return already emptied the field; SwiftUI's own "" for that save may still arrive after new typing.
        var clearedOnSubmit = false
        init(parent: CaptureTextField) { self.parent = parent }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard parent.maximumLines <= 0 else { return }
            DispatchQueue.main.async { (textView as? Input)?.revealCaret() }
        }
        func textViewDidChange(_ textView: UITextView) {
            (textView as? Input)?.textChanged()
            let value = textView.text ?? ""
            recentEdits.append(value)
            if recentEdits.count > 24 { recentEdits.removeFirst() }
            parent.text = value
        }
        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.focused { parent.focused = true }
        }
        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.focused { parent.focused = false }
        }
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if parent.identifier == "note-body", textView.markedTextRange == nil,
               let input = textView as? Input {
                let source = (textView.text ?? "") as NSString
                let start = source.lineRange(for: NSRange(location: range.location, length: 0)).location
                let prefix = source.substring(with: NSRange(location: start, length: range.location - start))
                if text == " ", range.length == 0,
                   prefix.trimmingCharacters(in: .whitespaces) == "-" {
                    input.replaceNote(NSRange(location: range.location - 1, length: 1), with: "• ")
                    return false
                }
                // "[] " or "[ ] " at the start of a line starts a checklist.
                if text == " ", range.length == 0, ["[]", "[ ]"].contains(prefix.trimmingCharacters(in: .whitespaces)),
                   let box = prefix.range(of: #"\[ ?\]$"#, options: .regularExpression) {
                    let length = (String(prefix[box]) as NSString).length
                    input.replaceNote(NSRange(location: range.location - length, length: length), with: NoteRules.unchecked + " ")
                    return false
                }
                if text == "\n", range.length == 0,
                   let marker = prefix.range(of: #"^([ \t]*)(?:•|-|☐|☑|\d+\.) "#, options: .regularExpression) {
                    // A checklist carries on with an empty box.
                    let raw = String(prefix[marker])
                    let lead = raw.replacingOccurrences(of: NoteRules.checked, with: NoteRules.unchecked)
                    if prefix == raw {
                        input.replaceNote(NSRange(location: start, length: range.location - start), with: "")
                    } else {
                        let continuation = lead.replacingOccurrences(of: #"\d+(?=\. )"#, with: "", options: .regularExpression)
                        // Bullets continue at the same indentation; numbered lists increment.
                        let digits = lead.trimmingCharacters(in: .whitespaces).dropLast()
                        let next = Int(digits).map { lead.replacingOccurrences(of: String(digits), with: String($0 + 1)) } ?? continuation
                        input.replaceNote(range, with: "\n" + next)
                    }
                    return false
                }
            }
            // Return submits; the save routine validates the draft (an empty one closes the keyboard).
            guard text == "\n", !parent.allowsNewlines else { return true }
            parent.onSubmit()
            // A saved item clears the binding. Clear the field right now as well, so the next item can be
            // typed at once: otherwise SwiftUI's later update applies that "" over the new letters.
            if parent.text.isEmpty, !(textView.text ?? "").isEmpty {
                textView.text = ""
                (textView as? Input)?.textChanged()
                recentEdits = [""]
                clearedOnSubmit = true
            }
            return false
        }
    }
}

/// The app's round tick drawn over a note's checklist box: a ring, or filled with a white check once ticked.
final class BoxTick: UIView {
    private let ring = CAShapeLayer(), check = CAShapeLayer()
    private var shown: (Bool, UIColor)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.addSublayer(ring); layer.addSublayer(check)
        check.fillColor = UIColor.clear.cgColor; check.strokeColor = UIColor.white.cgColor
        check.lineCap = .round; check.lineJoin = .round
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func set(done: Bool, color: UIColor) {
        if let shown, shown.0 == done, shown.1 == color { return }
        let animate = shown != nil && shown?.0 != done && !UIAccessibility.isReduceMotionEnabled
        shown = (done, color)
        ring.fillColor = done ? color.cgColor : UIColor.clear.cgColor
        ring.strokeColor = done ? color.cgColor : UIColor.tertiaryLabel.cgColor
        check.isHidden = !done
        if animate {
            let pop = CASpringAnimation(keyPath: "transform.scale")
            pop.fromValue = 0.8; pop.toValue = 1; pop.damping = 12; pop.duration = pop.settlingDuration
            layer.add(pop, forKey: "pop")
        }
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let inset: CGFloat = 0.75
        ring.frame = bounds; check.frame = bounds
        ring.lineWidth = 1.5
        ring.path = UIBezierPath(ovalIn: bounds.insetBy(dx: inset, dy: inset)).cgPath
        let w = bounds.width, path = UIBezierPath()
        path.move(to: CGPoint(x: w * 0.28, y: w * 0.52))
        path.addLine(to: CGPoint(x: w * 0.44, y: w * 0.68))
        path.addLine(to: CGPoint(x: w * 0.73, y: w * 0.36))
        check.path = path.cgPath; check.lineWidth = max(1.6, w * 0.1)
    }
}
