import SwiftUI
import UniformTypeIdentifiers


enum SongSortOption: String, CaseIterable {
    case name = "sort_name"
    case dateAdded = "sort_date_added"
    case lastPlayed = "sort_last_played"
}


struct SelectedSongsSheetItem: Identifiable {
    let id = UUID()
    let songs: [Song]
}


struct SongsView: View {

    @Environment(MusicLibraryManager.self)
    private var library

    @Environment(AudioPlayerManager.self)
    private var audioPlayer


    @State private var showImporter = false
    @State private var searchText = ""
    @State private var sortOption: SongSortOption = .name

    @State private var selectedSong: Song?


    // MARK: - Edit

    @State private var editMode: EditMode = .inactive

    @State private var selectedSongIDs =
        Set<Song.ID>()

    @State private var showDeleteConfirmation =
        false


    // MARK: - Playlist Sheet

    @State private var playlistSheetItem:
        SelectedSongsSheetItem?


    // MARK: - Import

    @State private var isImporting = false
    @State private var importProgress = 0
    @State private var importTotal = 0



    // MARK: - Filter and sort

    /// The list as shown. Filtering and sorting 1000+ songs happens off the main
    /// thread, only when the library, the search text or the sort order changes,
    /// instead of on every redraw.
    @State private var shownSongs: [Song] = []
    @State private var hasShownSongs = false

    private struct ListKey: Equatable {
        let revision: UInt64
        let search: String
        let sort: SongSortOption
    }

    private var listKey: ListKey {
        // A new play date only reorders the list when it is sorted by last played.
        ListKey(revision: sortOption == .lastPlayed ? library.songRevision : library.contentRevision,
                search: searchText, sort: sortOption)
    }

    nonisolated private static func arrange(
        _ songs: [Song],
        words: [UUID: [String]],
        search: String,
        sort: SongSortOption
    ) -> [Song] {
        var result = songs
        let query = FuzzySearch.words(in: search)
        if !query.isEmpty {
            result = result.filter {
                FuzzySearch.matches(queryWords: query, candidateWords: words[$0.id] ?? [])
            }
        }
        switch sort {
        case .name:
            result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .dateAdded:
            result.sort { $0.dateAdded > $1.dateAdded }
        case .lastPlayed:
            result.sort { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
        }
        return result
    }

    private func refreshShownSongs(_ key: ListKey) async {
        let songs = library.songs
        if !hasShownSongs && key.search.isEmpty && songs.count <= 800 {
            // First appearance of a small library: show the list in the first frame.
            // A big one is sorted off the main thread, so opening the list does not hang.
            shownSongs = Self.arrange(songs, words: [:], search: "", sort: key.sort)
            hasShownSongs = true
            return
        }
        if !key.search.isEmpty {
            // Wait for a pause in typing.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
        }
        let words = key.search.isEmpty ? [:] : library.songSearchIndex
        let arranged = await Task.detached(priority: .userInitiated) {
            EchoPerformance.measure("Songs list arrange") {
                Self.arrange(songs, words: words, search: key.search, sort: key.sort)
            }
        }.value
        guard !Task.isCancelled else { return }
        shownSongs = arranged
        hasShownSongs = true
    }



    // MARK: - Body

    var body: some View {

        List(
            selection: $selectedSongIDs
        ) {

            ForEach(
                shownSongs
            ) { song in

                songRow(song)
            }


            // Zorgt dat de laatste nummers
            // niet achter MiniPlayer verdwijnen.

            Color.clear
                .frame(height: 105)
                .listRowBackground(
                    Color.clear
                )
                .listRowSeparator(.hidden)
        }

        .environment(
            \.editMode,
            $editMode
        )

        .task(id: listKey) {
            await refreshShownSongs(listKey)
        }

        .echoBackground()

        .navigationTitle(
            LocalizedStringKey(
                "songs_title"
            )
        )

        .navigationBarTitleDisplayMode(
            .large
        )


        // MARK: - Search

        .searchable(
            text: $searchText,
            placement:
                .navigationBarDrawer(
                    displayMode: .always
                ),
            prompt:
                Text(
                    "search_prompt"
                )
        )


        // MARK: - Toolbar

        .toolbar {

            // De native back-knop wordt automatisch
            // door LibraryView / NavigationStack geplaatst.


            ToolbarItem(
                placement: .topBarLeading
            ) {
                Group {

                Button(
                    editMode == .active
                    ?
                    LocalizedStringKey(
                        "action_done"
                    )
                    :
                    LocalizedStringKey(
                        "action_edit"
                    )
                ) {

                    withAnimation {

                        if editMode == .active {

                            editMode = .inactive

                            selectedSongIDs
                                .removeAll()

                        } else {

                            editMode = .active
                        }
                    }
                }
                }.tint(.primary)
            }



            if editMode == .active {

                ToolbarItemGroup(
                    placement:
                        .topBarTrailing
                ) {
                    Group {

                    Button {

                        let songsToAdd =
                            library.songs.filter {

                                selectedSongIDs
                                    .contains(
                                        $0.id
                                    )
                            }


                        playlistSheetItem =
                            SelectedSongsSheetItem(
                                songs:
                                    songsToAdd
                            )

                    } label: {

                        Image(
                            systemName:
                                "music.note.list"
                        )
                    }

                    .disabled(
                        selectedSongIDs.isEmpty
                    )


                    Button(
                        role: .destructive
                    ) {

                        showDeleteConfirmation =
                            true

                    } label: {

                        Image(
                            systemName:
                                "trash"
                        )
                    }

                    .tint(.red)

                    .disabled(
                        selectedSongIDs.isEmpty
                    )
                    }.tint(.primary)
                }

            } else {

                ToolbarItemGroup(
                    placement:
                        .topBarTrailing
                ) {
                    Group {

                    Menu {


                        // MARK: Name

                        Button {

                            sortOption = .name

                        } label: {

                            Label(
                                LocalizedStringKey(
                                    "sort_name"
                                ),
                                systemImage:
                                    sortOption == .name
                                    ?
                                    "checkmark"
                                    :
                                    ""
                            )
                        }



                        // MARK: Date

                        Button {

                            sortOption =
                                .dateAdded

                        } label: {

                            Label(
                                LocalizedStringKey(
                                    "sort_date_added"
                                ),
                                systemImage:
                                    sortOption == .dateAdded
                                    ?
                                    "checkmark"
                                    :
                                    ""
                            )
                        }



                        // MARK: Played

                        Button {

                            sortOption =
                                .lastPlayed

                        } label: {

                            Label(
                                LocalizedStringKey(
                                    "sort_last_played"
                                ),
                                systemImage:
                                    sortOption == .lastPlayed
                                    ?
                                    "checkmark"
                                    :
                                    ""
                            )
                        }

                    } label: {

                        Image(
                            systemName:
                                "arrow.up.arrow.down.circle"
                        )
                    }


                    // MARK: Add

                    Button {

                        showImporter = true

                    } label: {

                        Image(
                            systemName:
                                "plus"
                        )
                    }

                    .disabled(isImporting)
                    }.tint(.primary)
                }
            }
        }



        // MARK: - File Import

        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [
                .audio
            ],
            allowsMultipleSelection: true
        ) { result in

            switch result {

            case .success(let files):

                Task {

                    await MainActor.run {

                        importTotal =
                            files.count

                        importProgress = 0

                        isImporting = true
                    }


                    for file in files {

                        library.importSong(
                            from: file
                        )


                        await MainActor.run {

                            importProgress += 1
                        }


                        try?
                            await Task.sleep(
                                nanoseconds:
                                    10_000_000
                            )
                    }


                    await MainActor.run {

                        isImporting = false
                    }
                }


            case .failure(let error):

                print(
                    "Import fout:",
                    error.localizedDescription
                )
            }
        }



        // MARK: - Import Overlay

        .overlay {

            if isImporting {

                ZStack {

                    Color.black
                        .opacity(0.4)
                        .ignoresSafeArea()


                    VStack(
                        spacing: 16
                    ) {

                        ProgressView(
                            value:
                                Double(
                                    importProgress
                                ),
                            total:
                                Double(
                                    importTotal
                                )
                        )

                        .progressViewStyle(
                            .circular
                        )

                        .scaleEffect(1.5)


                        VStack(
                            spacing: 4
                        ) {

                            Text(
                                "Nummers importeren..."
                            )
                            .font(.headline)


                            Text(
                                "\(importProgress) van \(importTotal) geüpload"
                            )
                            .font(.subheadline)
                            .foregroundStyle(
                                .secondary
                            )
                        }
                    }

                    .padding(24)

                    .background(
                        .regularMaterial
                    )

                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: 16
                        )
                    )

                    .shadow(radius: 10)
                }
            }
        }



        // MARK: - Delete

        .alert(
            LocalizedStringKey(
                "alert_delete_songs_title"
            ),
            isPresented:
                $showDeleteConfirmation
        ) {

            Button(
                LocalizedStringKey(
                    "action_delete"
                ),
                role: .destructive
            ) {

                let songsToDelete =
                    library.songs.filter {

                        selectedSongIDs
                            .contains(
                                $0.id
                            )
                    }


                for song in songsToDelete {

                    library.deleteSong(
                        song
                    )
                }


                selectedSongIDs
                    .removeAll()

                editMode = .inactive
            }


            Button(
                LocalizedStringKey(
                    "action_cancel"
                ),
                role: .cancel
            ) {}

        } message: {

            Text(
                "alert_delete_songs_message \(selectedSongIDs.count)"
            )
        }



        // MARK: - Duplicate

        .alert(
            Text(
                "alert_duplicate_title"
            ),
            isPresented:
                Bindable(library)
                    .showDuplicateAlert
        ) {

            Button(
                String(
                    localized:
                        "action_skip"
                )
            ) {

                library.resolveDuplicate(
                    choice: .skip,
                    applyToAll: false
                )
            }


            Button(
                String(
                    localized:
                        "action_replace"
                ),
                role: .destructive
            ) {

                library.resolveDuplicate(
                    choice: .replace,
                    applyToAll: false
                )
            }


            Button(
                String(
                    localized:
                        "action_skip_all"
                )
            ) {

                library.resolveDuplicate(
                    choice: .skip,
                    applyToAll: true
                )
            }


            Button(
                String(
                    localized:
                        "action_replace_all"
                ),
                role: .destructive
            ) {

                library.resolveDuplicate(
                    choice: .replace,
                    applyToAll: true
                )
            }


            Button(
                String(
                    localized:
                        "action_cancel"
                ),
                role: .cancel
            ) {}

        } message: {

            Text(
                "alert_duplicate_message \(library.duplicateSongName)"
            )
        }



        // MARK: - Sheets

        .sheet(
            item:
                Bindable(library)
                    .songToAddToPlaylist
        ) { song in

            PlaylistPickerView(
                songs: [song]
            )
        }


        .sheet(
            item: $playlistSheetItem,
            onDismiss: {

                withAnimation {

                    editMode = .inactive

                    selectedSongIDs
                        .removeAll()
                }
            }
        ) { item in

            PlaylistPickerView(
                songs: item.songs
            )
        }


        .sheet(
            item: $selectedSong
        ) { song in

            SongOptionsView(
                song: song
            )
        }


        .sheet(
            isPresented:
                Bindable(library)
                    .showEditSheet
        ) {

            if
                let song =
                    library.editingSong
            {

                EditSongView(
                    song: song
                )
            }
        }
    }



    // MARK: - Song Row

    @ViewBuilder
    private func songRow(
        _ song: Song
    ) -> some View {

        HStack(
            spacing: 12
        ) {

            SongArtworkView(
                song: song,
                cornerRadius: 10
            )

            .frame(
                width: 50,
                height: 50
            )


            VStack(
                alignment: .leading,
                spacing: 2
            ) {

                Text(song.title)
                    .font(.headline)
                    .foregroundStyle(
                        .primary
                    )
                    .lineLimit(1)


                Text(song.artist)
                    .font(.caption)
                    .foregroundStyle(
                        .secondary
                    )
                    .lineLimit(1)
            }


            Spacer()


            if editMode == .inactive {

                Button {

                    selectedSong = song

                } label: {

                    Image(
                        systemName:
                            "ellipsis"
                    )
                    .font(.title3)
                    .foregroundStyle(
                        .secondary
                    )
                    .frame(
                        width: 44,
                        height: 44
                    )
                    .contentShape(
                        Rectangle()
                    )
                }

                .buttonStyle(.plain)
            }
        }

        .contentShape(
            Rectangle()
        )


        .modifier(PlayerCoverLaunchSource(song: song, coverSize: 50) {

            guard
                editMode == .inactive
            else {
                return
            }


            guard
                let url =
                    library.getURL(
                        for: song
                    )
            else {
                return
            }


            audioPlayer.lastPlaybackDirection =
                .fade


            audioPlayer.play(
                song: song,
                url: url,
                queue: [song]
            )


            audioPlayer.allSongs =
                library.songs


            audioPlayer.fillAutoNext(
                from: library.songs
            )
        })
        .songLongPressOptions(song, enabled: editMode == .inactive)


        .swipeActions(
            edge: .trailing,
            allowsFullSwipe: true
        ) {

            Button {

                library.toggleFavorite(
                    song
                )

            } label: {

                Label(
                    library.isFavorite(song)
                    ?
                    LocalizedStringKey(
                        "action_remove"
                    )
                    :
                    LocalizedStringKey(
                        "action_favorite"
                    ),

                    systemImage:
                        library.isFavorite(song)
                        ?
                        "heart.slash"
                        :
                        "heart.fill"
                )
            }

            .tint(.accentColor)
        }
    }
}
