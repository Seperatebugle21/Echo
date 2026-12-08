package com.echomusic.android;

import android.content.Context;
import android.os.Environment;
import java.io.File;

/** Every folder Echo uses. App data lives in internal storage, music in the app's own Music folder. */
final class Dirs {
    private Dirs() {}

    static File ensure(File dir) {
        if (!dir.exists()) dir.mkdirs();
        return dir;
    }

    static File data(Context c) { return ensure(new File(c.getFilesDir(), "data")); }
    static File artwork(Context c) { return ensure(new File(c.getFilesDir(), "artwork")); }
    static File covers(Context c) { return ensure(new File(c.getFilesDir(), "playlist-covers")); }
    static File logs(Context c) { return ensure(new File(c.getFilesDir(), "logs")); }
    static File tmp(Context c) { return ensure(new File(c.getCacheDir(), "work")); }

    static File podcasts(Context c) {
        File external = c.getExternalFilesDir(Environment.DIRECTORY_PODCASTS);
        return ensure(external != null ? external : new File(c.getFilesDir(), "podcasts"));
    }

    static File music(Context c) {
        File external = c.getExternalFilesDir(Environment.DIRECTORY_MUSIC);
        return ensure(external != null ? new File(external, "Echo") : new File(c.getFilesDir(), "music"));
    }

    static File artworkFile(Context c, String id, boolean small) {
        return new File(artwork(c), small ? id + "_s.jpg" : id + ".jpg");
    }

    /** A file name without characters Android or other systems refuse. */
    static String safeName(String name, String fallback) {
        String cleaned = name == null ? "" : name.replaceAll("[<>:\"/\\\\|?*\\u0000-\\u001f]", " ").replaceAll("\\s+", " ").trim();
        cleaned = cleaned.replaceAll("[. ]+$", "");
        if (cleaned.isEmpty()) cleaned = fallback;
        return cleaned.length() > 150 ? cleaned.substring(0, 150) : cleaned;
    }

    /** "name.mp3", "name (2).mp3", ... in dir. */
    static File unique(File dir, String base, String ext) {
        File candidate = new File(dir, base + ext);
        int n = 2;
        while (candidate.exists()) candidate = new File(dir, base + " (" + (n++) + ")" + ext);
        return candidate;
    }

    static String extension(String name) {
        if (name == null) return "";
        int dot = name.lastIndexOf('.');
        int slash = name.lastIndexOf('/');
        return dot > slash && dot >= 0 ? name.substring(dot).toLowerCase() : "";
    }

    static void deleteRecursive(File f) {
        if (f == null || !f.exists()) return;
        File[] children = f.listFiles();
        if (children != null) for (File child : children) deleteRecursive(child);
        f.delete();
    }
}
