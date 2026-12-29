import SwiftUI

struct PicksView: View {
    @Environment(Library.self) private var library
    @State private var controller = PicksController()
    @State private var preview = false
    @State private var settings = false
    @State private var profile = false
    @FocusState private var editingPrompt: Bool
    private enum Destination: Hashable { case picks, answer(Int) }
    private var preferences: PickProfile {
        get { library.data.picks ?? PickProfile() }
        nonmutating set { library.data.picks = newValue }
    }

    var body: some View {
        @Bindable var controller = controller
        ScrollViewReader { reader in
            ScrollView { conversation }
                .scrollDismissesKeyboard(.immediately)
                .onChange(of: controller.dialogue.count) { old, count in
                    guard count > old, let latest = controller.dialogue.last else { return }
                    let target: Destination = latest.answer == nil ? .picks : .answer(count - 1)
                    reader.scrollTo(target, anchor: .top)
                }
        }
        .background(Ink.base)
        .navigationTitle("Picks")
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editingPrompt = false }
            }
            ToolbarItem(placement: .topBarLeading) { LanguageButton().disabled(controller.busy != nil) }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Taste profile", systemImage: "slider.horizontal.3") { editingPrompt = false; profile = true }
                    .disabled(controller.busy != nil)
                Button("ChatGPT settings", systemImage: "gearshape") { editingPrompt = false; settings = true }
                    .disabled(controller.busy != nil)
            }
        }
        .onDisappear { editingPrompt = false }
        .task { controller.start() }
        .sheet(item: $controller.browser, onDismiss: { controller.cancelSignIn() }) { browser in browser.ignoresSafeArea() }
        .sheet(isPresented: $preview) { previewSheet }
        .sheet(isPresented: $profile) { profileSheet }
        .sheet(isPresented: $settings) { settingsSheet }
    }

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 18) {
            if controller.account == nil {
                Text("Get personalized manga and manhwa recommendations with your ChatGPT plan.")
                connection
            }
            if let issue = controller.problem { problemText(issue) }
            if let busy = controller.busy { HStack { ProgressView(); Text(local(busy)) } }
            if controller.account != nil { composer }
            if let notice = controller.notice { Text(local(notice)).font(.footnote) }
            if let list = controller.list {
                Text(list.prompt).font(.title2.bold()).id(Destination.picks)
                if list.language == library.data.language {
                    ForEach(Array(list.cards.enumerated()), id: \.element.id) { index, item in
                        card(item, index: index)
                        Divider()
                    }
                } else { Text("Switch back to the original chapter language to open these picks.") }
            }
            ForEach(Array(controller.dialogue.indices.reversed()), id: \.self) { i in
                if let answer = controller.dialogue[i].answer {
                    Text(controller.dialogue[i].prompt).bold().id(Destination.answer(i))
                    Text(verbatim: answer)
                }
            }
            usage
        }.padding(Ink.gutter).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var previewSheet: some View {
        NavigationStack {
            ScrollView {
                Text(verbatim: (try? controller.request(library.data).preview()) ?? "")
                    .font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding()
            }.navigationTitle("Data for ChatGPT").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { preview = false } }
        }
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                if let current = controller.account {
                    Section {
                        Text(current.email.isEmpty ? "ChatGPT" : current.email)
                        modelPicker
                        Button("Refresh models") { controller.refresh() }
                        Button("Sign out", role: .destructive) { controller.signOut(); settings = false }
                    }.disabled(controller.busy != nil)
                } else { Text("Sign in from Picks to choose a model.") }
                if let problem = controller.problem { problemText(problem) }
                usage
            }.navigationTitle("ChatGPT settings").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { settings = false } }
        }
    }

    private func local(_ text: String) -> String { library.text(text) }

    private func problemText(_ message: String) -> some View {
        Text(local(message) + (controller.diagnostic.map { " (\($0))" } ?? ""))
            .foregroundStyle(.orange)
    }

    private var usage: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Requests use your ChatGPT allowance or credits. Suggested titles are checked on MangaDex and, when needed, free chapter providers.")
                .font(.footnote).foregroundStyle(.secondary)
            Link("Manage usage", destination: URL(string: "https://chatgpt.com/settings/usage")!)
        }
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(controller.registrations) { registration in
                Button(registration.email.isEmpty ? "ChatGPT" : registration.email) { controller.signIn(registration) }
            }
            Button { controller.signIn() } label: {
                Text(local(controller.registrations.isEmpty ? "Continue with ChatGPT" : "Use another account"))
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 40)
            }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
        }.disabled(controller.busy != nil)
    }

    private var modelPicker: some View {
        Picker("Model", selection: Binding(get: { controller.selected }, set: controller.choose)) {
            if !controller.ready { Text("Choose a model").tag(controller.selected) }
            ForEach(controller.models) { model in Text(model.label).tag(model.id) }
        }.pickerStyle(.menu)
    }

    private var composer: some View {
        @Bindable var controller = controller
        return VStack(alignment: .leading, spacing: 12) {
            Picker("Type", selection: $controller.category) {
                Text("All").tag("All")
                Text("Manga").tag("Manga")
                Text("Manhwa").tag("Manhwa")
            }.pickerStyle(.segmented)
            TextField(local(controller.dialogue.isEmpty ? "What would you like to read?" : "Ask about these picks or request others"),
                      text: $controller.prompt, axis: .vertical)
                .focused($editingPrompt)
                .lineLimit(2...6).padding().background(.quaternary, in: .rect(cornerRadius: 16))
            Toggle("Include reading history and saved titles", isOn: Binding(
                get: { preferences.includeLibrary }, set: { preferences.includeLibrary = $0 }))
            Button("Preview data for ChatGPT") { editingPrompt = false; preview = true }.font(.subheadline)
            modelPicker
            HStack {
                Button {
                    editingPrompt = false
                    controller.submit(library)
                } label: {
                    Label(local(controller.dialogue.isEmpty ? "Get picks" : "Follow up"), systemImage: "sparkles")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }.buttonStyle(.glassProminent)
                    .disabled(!controller.ready || controller.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !controller.dialogue.isEmpty {
                    Button("New chat") { editingPrompt = false; controller.reset() }.buttonStyle(.glass)
                }
            }
        }.disabled(controller.busy != nil)
    }

    private func card(_ item: MatchedPick, index: Int) -> some View {
        let vote = preferences.votes.first { $0.title == item.book.title }?.value
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                NavigationLink { TitleView(book: item.book) } label: {
                    HStack(alignment: .top, spacing: 14) {
                        Artwork(book: item.book).frame(width: 92, height: 134).clipShape(.rect(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: "\(index + 1). \(library.name(item.book))").font(.headline)
                            Text(item.pick.synopsis).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
                SaveButton(book: item.book)
            }
            Text(item.pick.why).font(.callout)
            HStack {
                Button("More like this", systemImage: vote == 1 ? "hand.thumbsup.fill" : "hand.thumbsup") {
                    preferences.vote(item.book.title, 1)
                }
                Button("Not for me", systemImage: vote == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown") {
                    preferences.vote(item.book.title, -1)
                }
            }.font(.footnote).buttonStyle(.bordered)
        }
    }

    private var profileSheet: some View {
        NavigationStack {
            List {
                Section("Preferences") {
                    TextField("What do you like or avoid?", text: Binding(
                        get: { preferences.notes }, set: { preferences.notes = $0 }), axis: .vertical)
                        .lineLimit(3...8)
                }
                Section("Recent requests") {
                    ForEach(preferences.requests) { request in
                        Button(request.prompt) { controller.reopen(request); profile = false }
                    }.onDelete { preferences.requests.remove(atOffsets: $0) }
                }
                Section("Ratings") {
                    ForEach(preferences.votes, id: \.title) { vote in
                        Label(vote.title, systemImage: vote.value > 0 ? "hand.thumbsup" : "hand.thumbsdown")
                    }.onDelete { preferences.votes.remove(atOffsets: $0) }
                }
            }.scrollDismissesKeyboard(.immediately)
                .navigationTitle("Taste profile").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { profile = false } }
        }
    }
}
