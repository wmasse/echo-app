import AppKit
import SwiftUI

// MARK: - Friend editor

struct PersonEditorSheet: View {
    let request: PersonEditRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router

    @State private var name: String
    @State private var emoji: String
    @State private var colorIndex: Int
    @State private var notes: String
    @FocusState private var emojiFocused: Bool

    init(request: PersonEditRequest) {
        self.request = request
        let person = request.person
        _name = State(initialValue: person?.name ?? "")
        _emoji = State(initialValue: person?.emoji ?? "")
        _colorIndex = State(initialValue: person?.colorIndex ?? Int.random(in: 0..<PersonPalette.colors.count))
        _notes = State(initialValue: person?.notes ?? "")
    }

    private var isNew: Bool { request.person == nil }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var preview: Person {
        Person(name: trimmedName.isEmpty ? "?" : trimmedName, emoji: emoji, colorIndex: colorIndex)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                PersonAvatar(person: preview, size: 76)
                    .animation(.snappy, value: colorIndex)
                Text(isNew ? "New Friend" : "Edit \(request.person?.firstName ?? "")")
                    .font(.title2.weight(.bold))
            }
            .padding(.top, 24)

            Form {
                TextField("Name", text: $name, prompt: Text("Who puts you on?"))

                HStack {
                    TextField("Emoji", text: $emoji, prompt: Text("Optional"))
                        .focused($emojiFocused)
                        .onChange(of: emoji) { _, new in
                            if new.count > 1 { emoji = String(new.suffix(1)) }
                        }
                    Button("Pick…") {
                        emojiFocused = true
                        NSApp.orderFrontCharacterPalette(nil)
                    }
                    if !emoji.isEmpty {
                        Button("Clear") { emoji = "" }
                    }
                }

                LabeledContent("Color") {
                    HStack(spacing: 7) {
                        ForEach(PersonPalette.colors.indices, id: \.self) { index in
                            Circle()
                                .fill(PersonPalette.colors[index].gradient)
                                .frame(width: 20, height: 20)
                                .overlay(Circle().strokeBorder(.white, lineWidth: colorIndex == index ? 2.5 : 0))
                                .shadow(color: .black.opacity(colorIndex == index ? 0.3 : 0), radius: 2)
                                .onTapGesture { colorIndex = index }
                        }
                    }
                }

                TextField("Notes", text: $notes, prompt: Text("How you know them, what they're into…"), axis: .vertical)
                    .lineLimit(3...6)

                if !request.thenCredit.isEmpty {
                    LabeledContent("Will credit") {
                        Text(request.thenCredit.map(\.name).joined(separator: ", "))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Friend" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmedName.isEmpty)
            }
            .padding(20)
        }
        .frame(width: 460)
    }

    private func save() {
        if var person = request.person {
            person.name = trimmedName
            person.emoji = emoji
            person.colorIndex = colorIndex
            person.notes = notes
            library.updatePerson(person)
        } else {
            let person = library.addPerson(name: trimmedName, emoji: emoji, colorIndex: colorIndex, notes: notes)
            for item in request.thenCredit {
                library.add(item, from: [person.id], reaction: .heard)
            }
            router.selection = .person(person.id)
            if request.thenCredit.isEmpty {
                router.show("Added \(person.firstName)")
            } else {
                router.show("Added \(person.firstName) and credited “\(request.thenCredit[0].name)”")
            }
        }
        dismiss()
    }
}

// MARK: - Recommendation editor

struct EditRecommendationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library
    @State private var draft: Recommendation

    init(rec: Recommendation) {
        _draft = State(initialValue: rec)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ArtworkView(url: draft.item.imageURL, kind: draft.item.kind, size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(draft.item.name).font(.title3.weight(.semibold)).lineLimit(2)
                    Text(draft.item.subtitle).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding([.horizontal, .top], 20)

            Form {
                Section("Who put you on?") {
                    FlowLayout(spacing: 6) {
                        ForEach(library.sortedPeople) { person in
                            PersonChip(person: person, isOn: draft.personIDs.contains(person.id)) {
                                if let i = draft.personIDs.firstIndex(of: person.id) {
                                    if draft.personIDs.count > 1 { draft.personIDs.remove(at: i) }
                                } else {
                                    draft.personIDs.append(person.id)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    TextField("Note", text: $draft.note, prompt: Text("Where, when, why they sent it"), axis: .vertical)
                        .lineLimit(2...6)
                    Picker("How it landed", selection: $draft.reaction) {
                        ForEach(Reaction.allCases, id: \.self) { r in
                            Label(r.label, systemImage: r.symbol).tag(r)
                        }
                    }
                    DatePicker("Put on", selection: $draft.addedAt, in: ...Date(), displayedComponents: .date)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    var updated = draft
                    if let original = library.recommendation(id: draft.id), original.reaction != draft.reaction {
                        updated.reactedAt = draft.reaction == .unheard ? nil : Date()
                    }
                    library.update(updated)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(20)
        }
        .frame(width: 500, height: 540)
    }
}
