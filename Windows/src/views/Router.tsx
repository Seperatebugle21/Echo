import type { Route } from '../store/ui';
import type { AppTab } from '../store/settings';
import { HomeView } from './Home';
import { AlbumDetail, AlbumsView, ArtistDetail, ArtistsView, FavoritesView, LibraryView, PlaylistDetail, PlaylistsView, RecentAddedView, RecentPlayedView, SmartSongsView, SongsView } from './Library';
import { FetchQueueView, FetchView, OnlineAlbumView, OnlineArtistView, OnlineCollectionView } from './Fetch';
import { SearchView } from './Search';
import { PodcastDetail, PodcastsView } from './Podcasts';
import { SettingsPageView, SettingsView } from './Settings';

export function TabRoot({ tab }: { tab: AppTab }) {
  switch (tab) {
    case 'home': return <HomeView />;
    case 'library': return <LibraryView />;
    case 'podcasts': return <PodcastsView />;
    case 'fetch': return <FetchView />;
    case 'search': return <SearchView />;
    case 'settings': return <SettingsView />;
    case 'playlists': return <PlaylistsView />;
    case 'favorites': return <FavoritesView />;
    case 'songs': return <SongsView />;
  }
}

export function RouteView({ route }: { route: Route }) {
  switch (route.name) {
    case 'songs': return <SongsView />;
    case 'albums': return <AlbumsView />;
    case 'favoriteAlbums': return <AlbumsView favoritesOnly />;
    case 'artists': return <ArtistsView />;
    case 'playlists': return <PlaylistsView />;
    case 'favorites': return <FavoritesView />;
    case 'recentAdded': return <RecentAddedView />;
    case 'recentPlayed': return <RecentPlayedView />;
    case 'album': return <AlbumDetail id={route.id} />;
    case 'artist': return <ArtistDetail id={route.id} />;
    case 'playlist': return <PlaylistDetail id={route.id} />;
    case 'mix': return null;
    case 'smart': return <SmartSongsView title={route.title} songs={route.songs ?? []} />;
    case 'onlineAlbum': return <OnlineAlbumView album={route.album} />;
    case 'onlineArtist': return <OnlineArtistView artist={route.artist} />;
    case 'onlineCollection': return <OnlineCollectionView collection={route.collection} kind={route.kind} url={route.url} />;
    case 'podcast': return <PodcastDetail show={route.show} />;
    case 'fetchQueue': return <FetchQueueView />;
    case 'settings': return <SettingsPageView page={route.page} />;
    case 'tab': return <TabRoot tab={route.tab} />;
  }
}
