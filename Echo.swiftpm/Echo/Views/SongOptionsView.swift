import SwiftUI

struct SongOptionsView: View {
    
    @Environment(MusicLibraryManager.self) private var library
    @Environment(AudioPlayerManager.self) private var audioPlayer
    @Environment(\.dismiss) private var dismiss
    
    @State private var showDeleteConfirmation = false
    @State private var showArtworkSearch = false
    @State private var shareSubject: EchoShareSubject?
    
    let song: Song
    
    
    var body: some View {
        
        VStack(spacing: 20) {
            
            // Sleep-indicator
            Capsule()
                .fill(.secondary.opacity(0.4))
                .frame(width: 40, height: 5)
                .padding(.top, 10)
            
            
            // Song informatie — blijft vast staan
            HStack(spacing: 15) {
                
                SongCoverImage(song: song, pixels: 200)
                    .frame(width: 65, height: 65)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                
                
                VStack(
                    alignment: .leading,
                    spacing: 5
                ) {
                    
                    Text(song.title)
                        .font(.headline)
                        .lineLimit(2)
                    
                    Text(song.artist)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                
                Spacer()
            }
            .padding(.horizontal)
            
            
            Divider()
                .padding(.horizontal)
            
            
            // Alleen de acties scrollen
            ScrollView {
                
                VStack(spacing: 20) {
                    
                    // Speel nu
                    Button {
                        
                        if let url = library.getURL(for: song) {
                            
                            audioPlayer.play(
                                song: song,
                                url: url,
                                queue: library.songs
                            )
                        }
                        
                        dismiss()
                        
                    } label: {
                        
                        Label(
                            LocalizedStringKey("action_play_now"),
                            systemImage: "play.fill"
                        )
                        .frame(
                            maxWidth: .infinity,
                            alignment: .leading
                        )
                    }
                    
                    
                    Button {
                        audioPlayer.startEchoFlow(from: song)
                        dismiss()
                    } label: {
                        Label("smart_flow_start", systemImage: "waveform")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    // Speel als volgende
                    Button {
                        
                        audioPlayer.playNext(song)
                        dismiss()
                        
                    } label: {
                        
                        Label(
                            LocalizedStringKey("action_play_next"),
                            systemImage: "text.insert"
                        )
                        .frame(
                            maxWidth: .infinity,
                            alignment: .leading
                        )
                    }
                    
                    
                    // Voeg toe aan wachtrij
                    Button {
                        
                        audioPlayer.addToQueue(song)
                        dismiss()
                        
                    } label: {
                        
                        Label(
                            LocalizedStringKey("action_add_to_queue"),
                            systemImage: "text.append"
                        )
                        .frame(
                            maxWidth: .infinity,
                            alignment: .leading
                        )
                    }
                    
                    
                    // Voeg toe aan playlist
                    Button {
                        
                        library.songToAddToPlaylist = song
                        dismiss()
                        
                    } label: {
                        
                        Label(
                            LocalizedStringKey("action_add_to_playlist"),
                            systemImage: "music.note.list"
                        )
                        .frame(
                            maxWidth: .infinity,
                            alignment: .leading
                        )
                    }
                    
                    
                    // Favorieten
                    Button {
                        
                        library.toggleFavorite(song)
                        dismiss()
                        
                    } label: {
                        
                        Label(
                            library.isFavorite(song)
                            ? LocalizedStringKey("action_remove_from_favorites")
                            : LocalizedStringKey("action_add_to_favorites"),
                            systemImage:
                                library.isFavorite(song)
                            ? "heart.slash"
                            : "heart"
                        )
                        .frame(
                            maxWidth: .infinity,
                            alignment: .leading
                        )
                    }
                    
                    
                    // Op de Apple Watch zetten
                    SendToWatchButton { [song] }

                    // Naar de gekoppelde pc sturen
                    SendToPCButton { [song] }


                    Divider()
                        .padding(.vertical, 8)
                    
                    
                    // Wijzig info
                    Button {
                        
                        library.editingSong = song
                        library.showEditSheet = true
                        dismiss()
                        
                    } label: {
                        
                        Label(
                            LocalizedStringKey("action_edit_info"),
                            systemImage: "pencil"
                        )
                        .frame(
                            maxWidth: .infinity,
                            alignment: .leading
                        )
                    }
                    
                    
                    // Betere cover zoeken
                    Button {
                        showArtworkSearch = true
                    } label: {
                        Label(
                            LocalizedStringKey("song_artwork_find"),
                            systemImage: "photo.badge.magnifyingglass"
                        )
                        .frame(
                            maxWidth: .infinity,
                            alignment: .leading
                        )
                    }
                    .sheet(isPresented: $showArtworkSearch) {
                        SongArtworkSearchView(song: song) { dismiss() }
                    }


                    // Delen met een andere Echo (QR-code, link of tekst)
                    if song.podcastEpisodeID == nil {
                        Menu {
                            EchoShareMenuItems(subject: .song(song)) { shareSubject = .song(song) }
                        } label: {
                            Label(
                                LocalizedStringKey("share_title"),
                                systemImage: "square.and.arrow.up"
                            )
                            .frame(
                                maxWidth: .infinity,
                                alignment: .leading
                            )
                        }
                    }


                    // Niet meer aanraden: weg uit autoplay, Flow en aanbevelingen
                    if song.podcastEpisodeID == nil {
                        Button {
                            EchoTaste.shared.hide(song)
                            dismiss()
                        } label: {
                            Label(
                                LocalizedStringKey("taste_not_interested"),
                                systemImage: "hand.thumbsdown"
                            )
                            .frame(
                                maxWidth: .infinity,
                                alignment: .leading
                            )
                        }
                    }


                    // Verwijder
                    Button(role: .destructive) {
                        
                        showDeleteConfirmation = true
                        
                    } label: {
                        
                        Label(
                            LocalizedStringKey("action_delete"),
                            systemImage: "trash"
                        )
                        .frame(
                            maxWidth: .infinity,
                            alignment: .leading
                        )
                    }
                    .confirmationDialog(
                        LocalizedStringKey("alert_delete_single_song_title"),
                        isPresented: $showDeleteConfirmation,
                        titleVisibility: .visible
                    ) {
                        
                        Button(
                            LocalizedStringKey("action_delete"),
                            role: .destructive
                        ) {
                            
                            library.deleteSong(song)
                            dismiss()
                        }
                        
                        Button(
                            LocalizedStringKey("action_cancel"),
                            role: .cancel
                        ) {
                            
                        }
                        
                    } message: {
                        
                        Text("alert_delete_single_song_message \(song.title)")
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 20)
            }
        }
        .tint(.primary)
        .presentationDetents([
            .height(490)
        ])
        .presentationCornerRadius(30)
        .presentationBackground(.thinMaterial)
        .echoShareQR($shareSubject)
    }
}
