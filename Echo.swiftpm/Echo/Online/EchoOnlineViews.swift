import SwiftUI
import AuthenticationServices

// ============================================================
// MARK: - Echo Online: the hub
// ============================================================

/// A localized string, formatted when there are arguments.
func OL(_ key: String, _ args: CVarArg...) -> String {
    args.isEmpty ? EchoLocalization.string(key) : String(format: EchoLocalization.string(key), arguments: args)
}

enum OnlinePalette {
    static let colors: [Color] = [
        Color(red: 1.0, green: 0.27, blue: 0.36), Color(red: 1.0, green: 0.58, blue: 0.0), Color(red: 0.98, green: 0.8, blue: 0.08),
        Color(red: 0.2, green: 0.78, blue: 0.35), Color(red: 0.19, green: 0.69, blue: 0.78), Color(red: 0.04, green: 0.52, blue: 1.0),
        Color(red: 0.37, green: 0.36, blue: 0.9), Color(red: 0.75, green: 0.35, blue: 0.95),
    ]
    static func color(_ index: Int) -> Color { colors[((index % colors.count) + colors.count) % colors.count] }
}

struct OnlineAvatar: View {
    let name: String
    let color: Int
    /// The profile photo; the initial on the colour shows until it has loaded, or without one.
    var url: String? = nil
    var size: CGFloat = 44
    var online = false

    var body: some View {
        let tint = OnlinePalette.color(color)
        Text(String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [tint, tint.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing), in: .circle)
            .overlay {
                if let url, let link = URL(string: url) {
                    AsyncImage(url: link, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() } else { Color.clear }
                    }
                    .frame(width: size, height: size)
                    .clipShape(.circle)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if online {
                    Circle().fill(.green).frame(width: size * 0.28, height: size * 0.28)
                        .overlay { Circle().strokeBorder(Color(.systemBackground), lineWidth: 2) }
                }
            }
            .accessibilityHidden(true)
    }
}

/// The cover of a friend's song: this library's copy, the YouTube thumbnail, or a placeholder.
struct OnlineTrackCover: View {
    let track: OnlineTrack?
    var cornerRadius: CGFloat = 10
    var tint: Color = .accentColor

    var body: some View {
        ZStack {
            if let track, let song = EchoOnline.shared.localSong(for: track) {
                SongCoverImage(song: song)
            } else if let url = track?.artworkURL {
                AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { placeholder }
            } else {
                placeholder
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        LinearGradient(colors: [tint.opacity(0.85), tint.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay { Image(systemName: "music.note").font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.85)) }
    }
}

struct EchoOnlineView: View {
    var showsClose = true
    @Environment(\.dismiss) private var dismiss
    @State private var online = EchoOnline.shared

    var body: some View {
        NavigationStack {
            Group {
                if !EchoOnlineConfig.isConfigured {
                    OnlineServerView()
                } else if online.isSignedIn {
                    OnlineHubView()
                } else {
                    OnlineWelcomeView()
                }
            }
            .sheet(isPresented: Binding(get: { online.isSignedIn && online.needsUsername }, set: { _ in })) {
                OnlineUsernameView().interactiveDismissDisabled()
            }
            .toolbar {
                if showsClose {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("action_close")
                    }
                }
            }
        }
    }
}

// MARK: - Welcome, sign up and sign in

struct OnlineWelcomeView: View {
    @State private var mode = 0
    @State private var email = ""
    @State private var password = ""
    @State private var username = ""
    @State private var busy = false
    @State private var message: String?
    @State private var success: String?
    @State private var phone = false
    @Environment(\.webAuthenticationSession) private var webAuth

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    Image(systemName: "person.2.wave.2.fill")
                        .font(.system(size: 54, weight: .semibold))
                        .foregroundStyle(.tint)
                        .padding(.top, 24)
                    Text("online_title").font(.largeTitle.weight(.heavy))
                    Text("online_intro").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)

                VStack(alignment: .leading, spacing: 12) {
                    feature("person.2.fill", "online_feature_friends")
                    feature("music.note.list", "online_feature_playlists")
                    feature("dot.radiowaves.left.and.right", "online_feature_rooms")
                    feature("trophy.fill", "online_feature_leaderboard")
                }
                .padding(18)
                .background(.thinMaterial, in: .rect(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 20)

                VStack(spacing: 10) {
                    providerButton("online_continue_apple", background: .black, foreground: .white) {
                        Image(systemName: "apple.logo").font(.title3)
                    } action: { Task { await signIn(.apple) } }
                    providerButton("online_continue_google", background: .white, foreground: .black) {
                        Text("G").font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(LinearGradient(colors: [.blue, .red, .yellow, .green], startPoint: .topLeading, endPoint: .bottomTrailing))
                    } action: { Task { await signIn(.google) } }
                    providerButton("online_continue_phone", background: Color.accentColor, foreground: .white) {
                        Image(systemName: "phone.fill").font(.title3)
                    } action: { phone = true }
                }
                .padding(.horizontal, 20)
                .disabled(busy)

                HStack(spacing: 12) {
                    Rectangle().fill(.quaternary).frame(height: 1)
                    Text("online_or_email").font(.caption.weight(.semibold)).foregroundStyle(.secondary).fixedSize()
                    Rectangle().fill(.quaternary).frame(height: 1)
                }
                .padding(.horizontal, 28)

                Picker("", selection: $mode) {
                    Text("online_sign_up").tag(0)
                    Text("online_sign_in").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)

                VStack(spacing: 0) {
                    if mode == 0 {
                        field("at", "online_username", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Divider().padding(.leading, 52)
                    }
                    field("envelope.fill", "online_email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Divider().padding(.leading, 52)
                    HStack(spacing: 14) {
                        Image(systemName: "lock.fill").foregroundStyle(.secondary).frame(width: 24)
                        SecureField(OL("online_password"), text: $password).textContentType(mode == 0 ? .newPassword : .password)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 50)
                }
                .background(.thinMaterial, in: .rect(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 20)

                if let message {
                    Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center).padding(.horizontal, 24)
                }
                if let success {
                    Text(success).font(.footnote).foregroundStyle(.green).multilineTextAlignment(.center).padding(.horizontal, 24)
                }

                Button {
                    Task { await submit() }
                } label: {
                    Group {
                        if busy { ProgressView() } else { Text(mode == 0 ? "online_create_account" : "online_sign_in") }
                    }
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(busy || !valid)
                .padding(.horizontal, 20)

                Text(mode == 0 ? "online_username_footer" : "online_sign_in_footer")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 28)

                NavigationLink { OnlineServerView() } label: {
                    Label("online_server", systemImage: "server.rack").font(.footnote)
                }
                .padding(.bottom, 30)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .echoBackground()
        .sheet(isPresented: $phone) { OnlinePhoneSignInView() }
    }

    private func providerButton<Icon: View>(_ key: LocalizedStringKey, background: Color, foreground: Color,
                                            @ViewBuilder icon: () -> Icon, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon().frame(width: 24)
                Text(key).font(.headline)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(background, in: .rect(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(HomePressStyle())
    }

    private func signIn(_ provider: OnlineProvider) async {
        message = nil
        success = nil
        busy = true
        defer { busy = false }
        do {
            let url = try EchoOnline.shared.authorizeURL(provider)
            let callback = try await webAuth.authenticate(using: url, callbackURLScheme: "echo")
            try EchoOnline.shared.finishSignIn(callback: callback)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch {
            message = error.localizedDescription
        }
    }

    private var valid: Bool {
        email.contains("@") && password.count >= 6 && (mode == 1 || username.trimmingCharacters(in: .whitespaces).count >= 3)
    }

    private func feature(_ symbol: String, _ key: LocalizedStringKey) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(.tint).frame(width: 28)
            Text(key).font(.subheadline)
        }
    }

    private func field(_ symbol: String, _ key: String, text: Binding<String>) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 24)
            TextField(OL(key), text: text)
        }
        .padding(.horizontal, 16).frame(minHeight: 50)
    }

    private func submit() async {
        busy = true
        message = nil
        success = nil
        defer { busy = false }
        do {
            if mode == 0 {
                let signedIn = try await EchoOnline.shared.signUp(email: email, password: password, username: username)
                if !signedIn { success = OL("online_confirm_email"); mode = 1 }
            } else {
                try await EchoOnline.shared.signIn(email: email, password: password)
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Signs in with a code sent by text message.
struct OnlinePhoneSignInView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var number = ""
    @State private var code = ""
    @State private var sent = false
    @State private var busy = false
    @State private var message: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: sent ? "message.badge.filled.fill" : "phone.circle.fill")
                        .font(.system(size: 52, weight: .semibold)).foregroundStyle(.tint)
                        .contentTransition(.symbolEffect(.replace))
                        .padding(.top, 20)
                    Text(sent ? OL("online_phone_sent", EchoOnline.phone(number)) : OL("online_phone_intro"))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
                    HStack(spacing: 14) {
                        Image(systemName: sent ? "number" : "phone.fill").foregroundStyle(.secondary).frame(width: 24)
                        if sent {
                            TextField(OL("online_phone_code"), text: $code)
                                .keyboardType(.numberPad).textContentType(.oneTimeCode).focused($focused)
                                .font(.title3.monospacedDigit())
                        } else {
                            TextField("+32 470 12 34 56", text: $number)
                                .keyboardType(.phonePad).textContentType(.telephoneNumber).focused($focused)
                        }
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54)
                    .background(.thinMaterial, in: .rect(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 20)

                    if let message {
                        Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center).padding(.horizontal, 24)
                    }

                    Button { Task { await submit() } } label: {
                        Group {
                            if busy { ProgressView() } else { Text(sent ? "online_sign_in" : "online_phone_send") }
                        }
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(busy || (sent ? code.filter(\.isNumber).count < 6 : number.filter(\.isNumber).count < 8))
                    .padding(.horizontal, 20)

                    if sent {
                        Button("online_phone_change") { withAnimation { sent = false; code = "" } }.font(.footnote)
                    } else {
                        Text("online_phone_footer").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 28)
                    }
                }
            }
            .echoBackground()
            .navigationTitle(Text("online_continue_phone"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action_cancel") { dismiss() } } }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func submit() async {
        busy = true
        message = nil
        defer { busy = false }
        do {
            if sent {
                try await EchoOnline.shared.verify(phone: number, code: code)
                dismiss()
            } else {
                try await EchoOnline.shared.sendCode(phone: number)
                withAnimation { sent = true }
                focused = true
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Phone, Google and Apple accounts pick a username after their first sign-in.
struct OnlineUsernameView: View {
    @State private var name = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "at.circle.fill").font(.system(size: 52, weight: .semibold)).foregroundStyle(.tint).padding(.top, 20)
                    Text("online_choose_username").font(.title2.weight(.bold))
                    Text("online_username_footer").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
                    HStack(spacing: 14) {
                        Image(systemName: "at").foregroundStyle(.secondary).frame(width: 24)
                        TextField(OL("online_username"), text: $name).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54)
                    .background(.thinMaterial, in: .rect(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 20)
                    if let message {
                        Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center).padding(.horizontal, 24)
                    }
                    Button {
                        Task {
                            busy = true
                            message = nil
                            do { try await EchoOnline.shared.setUsername(name) } catch { message = error.localizedDescription }
                            busy = false
                        }
                    } label: {
                        Group { if busy { ProgressView() } else { Text("online_continue") } }
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(busy || name.lowercased().trimmingCharacters(in: .whitespaces).range(of: "^[a-z0-9_.]{3,20}$", options: .regularExpression) == nil)
                    .padding(.horizontal, 20)
                    Button("online_sign_out", role: .destructive) { EchoOnline.shared.signOut() }.font(.footnote)
                }
            }
            .echoBackground()
        }
        .presentationDetents([.medium, .large])
    }
}

struct OnlineServerView: View {
    @AppStorage(EchoOnlineConfig.urlKey) private var url = ""
    @AppStorage(EchoOnlineConfig.keyKey) private var key = ""

    var body: some View {
        Form {
            Section {
                TextField(EchoOnlineConfig.defaultURL.isEmpty ? "https://….supabase.co" : EchoOnlineConfig.defaultURL, text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField(OL("online_server_key"), text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("online_server")
            } footer: {
                Text("online_server_footer")
            }
        }
        .navigationTitle(Text("online_server"))
    }
}

// MARK: - Hub

struct OnlineHubView: View {
    @State private var online = EchoOnline.shared
    @State private var joinCode = ""
    @State private var askRoom = false
    @State private var askJoin = false
    @State private var askPlaylist = false
    @State private var askPlaylistCode = false
    @State private var roomName = ""
    @State private var playlistName = ""
    @State private var openRoom = false
    @State private var choices: MornyeDownloadRequest?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if !online.incomingRequests.isEmpty { requestsBanner }
                if online.unseenInbox > 0 { inboxBanner }
                if let error = online.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.orange).padding(.horizontal, 20)
                }
                activitySection
                roomsSection
                OnlineAccountPlaylistsCard()
                playlistsSection
                discoverySection
                leaderboardSection
                friendsSection
            }
            .padding(.bottom, 40)
        }
        .refreshable {
            await online.refresh()
            await online.loadLeaderboard(days: 7)
            await online.loadDiscovery()
        }
        .echoBackground()
        .toolbarTitleDisplayMode(.inline)
        .task {
            await online.refresh()
            await online.loadLeaderboard(days: 7)
            await online.loadDiscovery()
        }
        .navigationDestination(isPresented: $openRoom) { OnlineRoomView() }
        .navigationDestination(isPresented: $online.openInbox) { OnlineInboxView() }
        .alert(Text("online_room_new"), isPresented: $askRoom) {
            TextField(OL("online_room_name"), text: $roomName)
            Button("action_cancel", role: .cancel) {}
            Button("online_room_start") {
                Task { if await online.createRoom(name: roomName.isEmpty ? OL("online_room_default", online.me?.name ?? "") : roomName) { openRoom = true } }
            }
        }
        .alert(Text("online_room_join"), isPresented: $askJoin) {
            TextField(OL("share_code_placeholder"), text: $joinCode).keyboardType(.numberPad)
            Button("action_cancel", role: .cancel) {}
            Button("online_join") { Task { if await online.joinRoom(code: joinCode) { openRoom = true } else { online.lastError = OL("online_room_not_found") } } }
        }
        .alert(Text("online_playlist_new"), isPresented: $askPlaylist) {
            TextField(OL("online_playlist_name"), text: $playlistName)
            Button("action_cancel", role: .cancel) {}
            Button("online_create") { Task { _ = await online.createSharedPlaylist(name: playlistName.isEmpty ? OL("online_playlist_default") : playlistName) } }
        }
        .alert(Text("online_playlist_join"), isPresented: $askPlaylistCode) {
            TextField(OL("online_invite_code"), text: $joinCode).textInputAutocapitalization(.characters)
            Button("action_cancel", role: .cancel) {}
            Button("online_join") { Task { if !(await online.joinPlaylist(code: joinCode)) { online.lastError = OL("online_playlist_not_found") } } }
        }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("online_title").font(.largeTitle.weight(.heavy))
                if let me = online.me { Text("@\(me.username)").font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
            NavigationLink { OnlineInboxView() } label: {
                Image(systemName: "tray.fill").font(.title3.weight(.medium)).frame(width: 44, height: 44)
                    .background(.thinMaterial, in: .circle)
                    .overlay(alignment: .topTrailing) {
                        if online.unseenInbox > 0 {
                            Text("\(online.unseenInbox)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18).background(.red, in: .capsule)
                                .offset(x: 4, y: -4)
                        }
                    }
            }
            .buttonStyle(HomePressStyle())
            .accessibilityLabel("online_inbox")
            NavigationLink { OnlineAddFriendView() } label: {
                Image(systemName: "person.badge.plus").font(.title3.weight(.medium)).frame(width: 44, height: 44)
                    .background(.thinMaterial, in: .circle)
            }
            .buttonStyle(HomePressStyle())
            .accessibilityLabel("online_add_friend")
            NavigationLink { OnlineProfileEditor() } label: {
                OnlineAvatar(name: online.me?.name ?? "?", color: online.me?.avatarColor ?? 0, url: online.me?.avatarUrl, size: 44)
            }
            .buttonStyle(HomePressStyle())
            .accessibilityLabel("online_profile")
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    private var requestsBanner: some View {
        NavigationLink { OnlineAddFriendView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.plus").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("online_requests").font(.headline)
                    Text(online.incomingRequests.map(\.name).joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text("\(online.incomingRequests.count)").font(.headline).padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.tint, in: .capsule).foregroundStyle(.white)
            }
            .padding(16)
            .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(HomePressStyle())
        .padding(.horizontal, 20)
    }

    private var inboxBanner: some View {
        NavigationLink { OnlineInboxView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "tray.and.arrow.down.fill").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("online_inbox_new").font(.headline)
                    let unseen = online.inbox.filter { !$0.seen }
                    Text(unseen.prefix(3).map { "\($0.senderName): \($0.title)" }.joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text("\(online.unseenInbox)").font(.headline).padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.tint, in: .capsule).foregroundStyle(.white)
            }
            .padding(16)
            .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(HomePressStyle())
        .padding(.horizontal, 20)
    }

    // MARK: Friends activity

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeSectionTitle(title: "online_activity").padding(.horizontal, 20)
            if online.friends.isEmpty {
                empty("person.2", "online_no_friends", action: ("online_add_friend", { }), link: true)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(online.friends) { friend in
                            NavigationLink { OnlineFriendView(friend: friend) } label: { activityCard(friend) }
                                .buttonStyle(HomePressStyle())
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func activityCard(_ friend: OnlineFriend) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                OnlineTrackCover(track: friend.track, cornerRadius: 16, tint: OnlinePalette.color(friend.avatarColor))
                    .frame(width: 150, height: 150)
                    .opacity(friend.track == nil ? 0.45 : 1)
                OnlineAvatar(name: friend.name, color: friend.avatarColor, url: friend.avatarUrl, size: 34, online: friend.isOnline)
                    .padding(8)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(friend.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let track = friend.track {
                    HStack(spacing: 4) {
                        if friend.isListening { Image(systemName: "waveform").font(.caption2.weight(.bold)).foregroundStyle(.tint).symbolEffect(.variableColor.iterative) }
                        Text(track.title).font(.caption).lineLimit(1)
                    }
                    Text(friend.isListening ? track.artist : relative(friend.activityAt)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text("online_nothing_playing").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 150, alignment: .leading)
        }
        .foregroundStyle(.primary)
    }

    // MARK: Rooms

    private var roomsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HomeSectionTitle(title: "online_rooms")
                Spacer()
                Menu {
                    Button { roomName = ""; askRoom = true } label: { Label("online_room_new", systemImage: "plus") }
                    Button { joinCode = ""; askJoin = true } label: { Label("online_room_join", systemImage: "number") }
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title2).symbolRenderingMode(.hierarchical)
                }
                .accessibilityLabel("online_room_new")
            }
            .padding(.horizontal, 20)
            if let room = online.room {
                Button { openRoom = true } label: { roomCard(name: room.name, host: room.members.first { $0.host == true }?.name ?? "", track: room.track, listeners: room.members.count, live: true, color: 5) }
                    .buttonStyle(HomePressStyle()).padding(.horizontal, 20)
            }
            let others = online.liveRooms.filter { $0.id != online.room?.id }
            if others.isEmpty && online.room == nil {
                Text("online_rooms_empty").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20)
            }
            ForEach(others) { room in
                Button { Task { if await online.joinRoom(room) { openRoom = true } } } label: {
                    roomCard(name: room.name, host: room.hostName, track: room.track, listeners: room.listeners, live: room.playing, color: room.avatarColor)
                }
                .buttonStyle(HomePressStyle()).padding(.horizontal, 20)
            }
        }
    }

    private func roomCard(name: String, host: String, track: OnlineTrack?, listeners: Int, live: Bool, color: Int) -> some View {
        HStack(spacing: 14) {
            OnlineTrackCover(track: track, cornerRadius: 12, tint: OnlinePalette.color(color)).frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if live { Text("online_live").font(.caption2.weight(.heavy)).padding(.horizontal, 6).padding(.vertical, 2).background(.red, in: .capsule).foregroundStyle(.white) }
                    Text(name).font(.headline).lineLimit(1)
                }
                Text(track.map { "\($0.title) · \($0.artist)" } ?? OL("online_nothing_playing")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Label(OL("online_room_people", listeners, host), systemImage: "person.2.fill").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
        .foregroundStyle(.primary)
    }

    // MARK: Shared playlists

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HomeSectionTitle(title: "online_shared_playlists")
                Spacer()
                Menu {
                    Button { playlistName = ""; askPlaylist = true } label: { Label("online_playlist_new", systemImage: "plus") }
                    Button { joinCode = ""; askPlaylistCode = true } label: { Label("online_playlist_join", systemImage: "number") }
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title2).symbolRenderingMode(.hierarchical)
                }
                .accessibilityLabel("online_playlist_new")
            }
            .padding(.horizontal, 20)
            if online.sharedPlaylists.isEmpty {
                Text("online_playlists_empty").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(online.sharedPlaylists) { shared in
                            NavigationLink { OnlineSharedPlaylistView(shared: shared) } label: { playlistCard(shared) }
                                .buttonStyle(HomePressStyle())
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func playlistCard(_ shared: OnlineSharedPlaylist) -> some View {
        let library = MusicLibraryManager.shared
        let local = library.playlists.first { $0.onlineID == shared.id }
        let songs = local.map { library.songs(in: $0) } ?? []
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                OnlineSharedCover(shared: shared, songs: songs)
                    .frame(width: 150, height: 150)
                HStack(spacing: -8) {
                    ForEach(shared.members.prefix(3)) { member in
                        OnlineAvatar(name: member.name, color: member.avatarColor, url: member.avatarUrl, size: 24)
                            .overlay { Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5) }
                    }
                }
                .padding(8)
            }
            Text(shared.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(OL("online_playlist_meta", shared.tracks, shared.members.count)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 150, alignment: .leading)
        .foregroundStyle(.primary)
    }

    // MARK: Daily discovery

    private var discoverySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeSectionLink(title: "online_discovery") { OnlineDiscoveryView() }
            Text("online_discovery_subtitle").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.top, -8)
            if online.discovery.isEmpty {
                Text("online_discovery_empty").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20)
            } else {
                VStack(spacing: 0) {
                    ForEach(online.discovery.prefix(5)) { item in
                        OnlineDiscoveryRow(item: item) { choices = $0 }
                        if item.id != online.discovery.prefix(5).last?.id { Divider().padding(.leading, 78) }
                    }
                }
                .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: Leaderboard

    private var leaderboardSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeSectionLink(title: "online_leaderboard") { OnlineLeaderboardView() }
            if !online.leaderboard.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(online.leaderboard.prefix(5).enumerated()), id: \.element.id) { index, entry in
                        OnlineLeaderboardRow(rank: index + 1, entry: entry)
                        if index < min(4, online.leaderboard.count - 1) { Divider().padding(.leading, 104) }
                    }
                }
                .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: Friends

    private var friendsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HomeSectionTitle(title: "online_friends")
                Spacer()
                Text("\(online.friends.count)").font(.headline).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            VStack(spacing: 0) {
                ForEach(online.friends) { friend in
                    NavigationLink { OnlineFriendView(friend: friend) } label: { OnlineFriendRow(friend: friend) }
                        .buttonStyle(.plain)
                    if friend.id != online.friends.last?.id { Divider().padding(.leading, 74) }
                }
                NavigationLink { OnlineAddFriendView() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "person.badge.plus").font(.title3).foregroundStyle(.tint).frame(width: 44, height: 44)
                        Text("online_add_friend").font(.body.weight(.medium))
                        Spacer()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 20)
        }
    }

    private func empty(_ symbol: String, _ key: LocalizedStringKey, action: (LocalizedStringKey, () -> Void), link: Bool) -> some View {
        NavigationLink { OnlineAddFriendView() } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(key).font(.subheadline)
                    Text(action.0).font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                }
                Spacer()
            }
            .padding(16)
            .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(HomePressStyle())
        .padding(.horizontal, 20)
    }
}

func relative(_ date: Date?) -> String {
    guard let date else { return "" }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .short
    formatter.locale = Locale(identifier: EchoLanguage.current.rawValue)
    return formatter.localizedString(for: date, relativeTo: Date())
}

/// Four covers in a square, like a playlist cover.
struct OnlineCollage: View {
    let songs: [Song]
    var tint: Color = .accentColor

    var body: some View {
        GeometryReader { geometry in
            let half = geometry.size.width / 2
            ZStack {
                if songs.count >= 4 {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) { cover(songs[0], half); cover(songs[1], half) }
                        HStack(spacing: 0) { cover(songs[2], half); cover(songs[3], half) }
                    }
                } else if let first = songs.first {
                    SongCoverImage(song: first).frame(width: geometry.size.width, height: geometry.size.height).clipped()
                } else {
                    LinearGradient(colors: [tint, tint.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay { Image(systemName: "person.2.fill").font(.largeTitle).foregroundStyle(.white.opacity(0.85)) }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func cover(_ song: Song, _ side: CGFloat) -> some View {
        SongCoverImage(song: song, pixels: 200).frame(width: side, height: side).clipped()
    }
}

struct OnlineFriendRow: View {
    let friend: OnlineFriend
    var body: some View {
        HStack(spacing: 14) {
            OnlineAvatar(name: friend.name, color: friend.avatarColor, url: friend.avatarUrl, size: 44, online: friend.isOnline)
            VStack(alignment: .leading, spacing: 2) {
                Text(friend.name).font(.body.weight(.semibold)).lineLimit(1)
                if let track = friend.track, friend.isListening {
                    Label("\(track.title) · \(track.artist)", systemImage: "waveform").font(.caption).foregroundStyle(.tint).lineLimit(1)
                } else {
                    Text("@\(friend.username)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .contentShape(.rect)
    }
}

struct OnlineDiscoveryRow: View {
    let item: OnlineDiscovery
    var ask: (MornyeDownloadRequest) -> Void

    var body: some View {
        HStack(spacing: 12) {
            OnlineTrackCover(track: item.track, cornerRadius: 8).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.medium)).lineLimit(1)
                Text(item.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Label(item.friends.joined(separator: ", "), systemImage: "person.2.fill").font(.caption2).foregroundStyle(.tint).lineLimit(1)
            }
            Spacer()
            Button {
                EchoOnline.shared.download([item.track], title: item.title, ask: ask)
            } label: {
                Image(systemName: "arrow.down.circle.fill").font(.title2).symbolRenderingMode(.hierarchical)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .accessibilityLabel("fetchurlviews_download")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }
}

struct OnlineLeaderboardRow: View {
    let rank: Int
    let entry: OnlineLeaderboardEntry
    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)").font(.title3.weight(.heavy).monospacedDigit())
                .foregroundStyle(rank == 1 ? Color.yellow : rank == 2 ? Color.gray : rank == 3 ? Color.orange : Color.secondary)
                .frame(width: 30)
            OnlineAvatar(name: entry.name, color: entry.avatarColor, url: entry.avatarUrl, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.me ? OL("online_you", entry.name) : entry.name).font(.body.weight(entry.me ? .bold : .semibold)).lineLimit(1)
                if let artist = entry.topArtist { Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(entry.listens)").font(.headline.monospacedDigit())
                Text(OL("online_minutes", entry.seconds / 60)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }
}

// MARK: - Leaderboard and discovery pages

struct OnlineLeaderboardView: View {
    @State private var online = EchoOnline.shared
    @State private var days = 7

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("", selection: $days) {
                    Text("online_week").tag(7)
                    Text("online_month").tag(30)
                    Text("online_year").tag(365)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                if online.leaderboard.count >= 3 { podium }
                VStack(spacing: 0) {
                    ForEach(Array(online.leaderboard.enumerated()), id: \.element.id) { index, entry in
                        OnlineLeaderboardRow(rank: index + 1, entry: entry)
                        if index < online.leaderboard.count - 1 { Divider().padding(.leading, 104) }
                    }
                }
                .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 20)
                Text("online_leaderboard_footer").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 24)
            }
            .padding(.vertical, 12)
        }
        .echoBackground()
        .navigationTitle(Text("online_leaderboard"))
        .task(id: days) { await online.loadLeaderboard(days: days) }
    }

    private var podium: some View {
        HStack(alignment: .bottom, spacing: 14) {
            step(online.leaderboard[1], rank: 2, height: 70)
            step(online.leaderboard[0], rank: 1, height: 100)
            step(online.leaderboard[2], rank: 3, height: 50)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private func step(_ entry: OnlineLeaderboardEntry, rank: Int, height: CGFloat) -> some View {
        VStack(spacing: 6) {
            if rank == 1 { Image(systemName: "crown.fill").foregroundStyle(.yellow) }
            OnlineAvatar(name: entry.name, color: entry.avatarColor, url: entry.avatarUrl, size: rank == 1 ? 64 : 52)
            Text(entry.name).font(.caption.weight(.semibold)).lineLimit(1)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(OnlinePalette.color(entry.avatarColor).gradient)
                .frame(height: height)
                .overlay { Text("\(entry.listens)").font(.headline.monospacedDigit()).foregroundStyle(.white) }
        }
        .frame(maxWidth: .infinity)
    }
}

struct OnlineDiscoveryView: View {
    @State private var online = EchoOnline.shared
    @State private var choices: MornyeDownloadRequest?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("online_discovery_subtitle").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20)
                if online.discovery.isEmpty {
                    Text("online_discovery_empty").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20)
                } else {
                    Button {
                        online.download(online.discovery.map(\.track), title: OL("online_discovery"), ask: { choices = $0 })
                    } label: {
                        Label(OL("share_download_rest", online.discovery.count), systemImage: "arrow.down.circle.fill")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal, 20)
                    VStack(spacing: 0) {
                        ForEach(online.discovery) { item in
                            OnlineDiscoveryRow(item: item) { choices = $0 }
                            if item.id != online.discovery.last?.id { Divider().padding(.leading, 78) }
                        }
                    }
                    .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
                    .padding(.horizontal, 20)
                }
            }
            .padding(.vertical, 12)
        }
        .echoBackground()
        .navigationTitle(Text("online_discovery"))
        .task { await online.loadDiscovery() }
        .refreshable { await online.loadDiscovery() }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
    }
}
