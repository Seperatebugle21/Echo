package com.echomusic.android;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.graphics.Bitmap;
import android.os.Build;
import android.os.IBinder;
import android.support.v4.media.MediaMetadataCompat;
import android.support.v4.media.session.MediaSessionCompat;
import android.support.v4.media.session.PlaybackStateCompat;
import androidx.core.app.NotificationCompat;
import androidx.core.app.ServiceCompat;
import androidx.core.content.ContextCompat;

/**
 * Keeps Echo playing with the screen off and shows the media controls on the lock screen,
 * in the notification shade and on Bluetooth devices. The audio itself plays in the web view.
 */
public class PlaybackService extends Service {
    static final String CHANNEL = "playback";
    static final int NOTIFICATION_ID = 1;
    static final String ACTION_UPDATE = "com.echomusic.android.UPDATE";

    /** What is playing, set by EchoPlugin. */
    static final class State {
        String title = "", artist = "", album = "";
        Bitmap artwork;
        boolean playing, hasSong;
        long durationMs, positionMs;
        float rate = 1f;
    }

    static volatile State state = new State();
    static PlaybackService instance;

    private MediaSessionCompat session;
    private boolean foreground;

    static void update(Context context, State next) {
        state = next;
        PlaybackService s = instance;
        if (s != null) { s.refresh(); return; }
        if (!next.hasSong || !next.playing) return;
        Intent intent = new Intent(context, PlaybackService.class).setAction(ACTION_UPDATE);
        try { ContextCompat.startForegroundService(context, intent); }
        catch (Exception e) { EchoPlugin.log(context, "could not start playback service " + e); }
    }

    static void stop(Context context) {
        PlaybackService s = instance;
        if (s != null) s.shutdown();
    }

    static MediaSessionCompat.Token token() {
        PlaybackService s = instance;
        return s != null && s.session != null ? s.session.getSessionToken() : null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        instance = this;
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(CHANNEL) == null) {
            NotificationChannel ch = new NotificationChannel(CHANNEL, getString(R.string.channel_playback), NotificationManager.IMPORTANCE_LOW);
            ch.setShowBadge(false);
            nm.createNotificationChannel(ch);
        }
        session = new MediaSessionCompat(this, "Echo");
        session.setCallback(new MediaSessionCompat.Callback() {
            @Override public void onPlay() { EchoPlugin.mediaAction("play", null); }
            @Override public void onPause() { EchoPlugin.mediaAction("pause", null); }
            @Override public void onSkipToNext() { EchoPlugin.mediaAction("nexttrack", null); }
            @Override public void onSkipToPrevious() { EchoPlugin.mediaAction("previoustrack", null); }
            @Override public void onSeekTo(long pos) { EchoPlugin.mediaAction("seekto", pos / 1000.0); }
            @Override public void onStop() { EchoPlugin.mediaAction("pause", null); }
            @Override public void onFastForward() { EchoPlugin.mediaAction("seekforward", null); }
            @Override public void onRewind() { EchoPlugin.mediaAction("seekbackward", null); }
        });
        Intent open = new Intent(this, MainActivity.class).setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        session.setSessionActivity(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT));
        session.setActive(true);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent != null ? intent.getAction() : null;
        if (action != null) {
            switch (action) {
                case "toggle": EchoPlugin.mediaAction(state.playing ? "pause" : "play", null); break;
                case "next": EchoPlugin.mediaAction("nexttrack", null); break;
                case "previous": EchoPlugin.mediaAction("previoustrack", null); break;
                default: break;
            }
        }
        refresh();
        if (!state.hasSong) shutdown();
        return START_NOT_STICKY;
    }

    private PendingIntent command(String action, int code) {
        Intent i = new Intent(this, PlaybackService.class).setAction(action);
        return PendingIntent.getService(this, code, i, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    void refresh() {
        State s = state;
        if (session == null) return;
        if (!s.hasSong) { shutdown(); return; }
        MediaMetadataCompat.Builder meta = new MediaMetadataCompat.Builder()
            .putString(MediaMetadataCompat.METADATA_KEY_TITLE, s.title)
            .putString(MediaMetadataCompat.METADATA_KEY_ARTIST, s.artist)
            .putString(MediaMetadataCompat.METADATA_KEY_ALBUM, s.album)
            .putLong(MediaMetadataCompat.METADATA_KEY_DURATION, s.durationMs > 0 ? s.durationMs : -1);
        if (s.artwork != null) meta.putBitmap(MediaMetadataCompat.METADATA_KEY_ALBUM_ART, s.artwork);
        session.setMetadata(meta.build());
        long actions = PlaybackStateCompat.ACTION_PLAY | PlaybackStateCompat.ACTION_PAUSE | PlaybackStateCompat.ACTION_PLAY_PAUSE
            | PlaybackStateCompat.ACTION_SKIP_TO_NEXT | PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS | PlaybackStateCompat.ACTION_SEEK_TO | PlaybackStateCompat.ACTION_STOP;
        session.setPlaybackState(new PlaybackStateCompat.Builder()
            .setActions(actions)
            .setState(s.playing ? PlaybackStateCompat.STATE_PLAYING : PlaybackStateCompat.STATE_PAUSED, s.positionMs, s.playing ? s.rate : 0f)
            .build());

        Intent open = new Intent(this, MainActivity.class).setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        NotificationCompat.Builder b = new NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_echo)
            .setContentTitle(s.title)
            .setContentText(s.artist)
            .setSubText(s.album)
            .setLargeIcon(s.artwork)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setOngoing(s.playing)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
            .setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT))
            .setDeleteIntent(command("dismiss", 9))
            .addAction(R.drawable.ic_previous, getString(R.string.action_previous), command("previous", 1))
            .addAction(s.playing ? R.drawable.ic_pause : R.drawable.ic_play, getString(s.playing ? R.string.action_pause : R.string.action_play), command("toggle", 2))
            .addAction(R.drawable.ic_next, getString(R.string.action_next), command("next", 3))
            .setStyle(new androidx.media.app.NotificationCompat.MediaStyle()
                .setMediaSession(session.getSessionToken())
                .setShowActionsInCompactView(0, 1, 2));
        Notification n = b.build();
        if (s.playing) {
            try {
                ServiceCompat.startForeground(this, NOTIFICATION_ID, n, Build.VERSION.SDK_INT >= 29 ? ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK : 0);
                foreground = true;
            } catch (Exception e) {
                EchoPlugin.log(this, "startForeground failed " + e);
                ((NotificationManager) getSystemService(NOTIFICATION_SERVICE)).notify(NOTIFICATION_ID, n);
            }
        } else {
            // Paused: the notification stays (and can be swiped away), the service may be stopped by the system.
            if (foreground) { ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_DETACH); foreground = false; }
            ((NotificationManager) getSystemService(NOTIFICATION_SERVICE)).notify(NOTIFICATION_ID, n);
        }
    }

    void shutdown() {
        if (foreground) { ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE); foreground = false; }
        ((NotificationManager) getSystemService(NOTIFICATION_SERVICE)).cancel(NOTIFICATION_ID);
        stopSelf();
    }

    @Override
    public void onTaskRemoved(Intent rootIntent) {
        shutdown();
        super.onTaskRemoved(rootIntent);
    }

    @Override
    public void onDestroy() {
        if (session != null) { session.setActive(false); session.release(); session = null; }
        ((NotificationManager) getSystemService(NOTIFICATION_SERVICE)).cancel(NOTIFICATION_ID);
        instance = null;
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }
}
