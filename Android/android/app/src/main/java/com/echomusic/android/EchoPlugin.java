package com.echomusic.android;

import android.app.Activity;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.os.Build;
import android.os.Process;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;
import android.util.Base64;
import androidx.activity.result.ActivityResult;
import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;
import androidx.core.content.ContextCompat;
import com.getcapacitor.JSArray;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.ActivityCallback;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.yausername.ffmpeg.FFmpeg;
import com.yausername.youtubedl_android.YoutubeDL;
import com.yausername.youtubedl_android.YoutubeDLRequest;
import com.yausername.youtubedl_android.YoutubeDLResponse;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.FileWriter;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.CookieHandler;
import java.net.CookieManager;
import java.net.CookiePolicy;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Date;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;
import java.util.zip.ZipOutputStream;
import kotlin.Unit;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/** Everything the interface asks of the phone: storage, network, files, yt-dlp, media controls. */
@CapacitorPlugin(name = "EchoNative")
public class EchoPlugin extends Plugin {
    static final String USER_AGENT = "Mozilla/5.0 (Linux; Android 14; SM-S918B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36";
    static final String[] AUDIO_EXTENSIONS = { ".mp3", ".m4a", ".aac", ".flac", ".wav", ".ogg", ".opus", ".wma", ".aif", ".aiff", ".alac", ".webm", ".mp4", ".3gp", ".amr" };

    private static EchoPlugin current;
    private final ExecutorService io = Executors.newCachedThreadPool();
    private final CountDownLatch ytdlpReady = new CountDownLatch(1);
    private volatile String ytdlpError;

    // MARK: Lifecycle

    @Override
    public void load() {
        current = this;
        if (getActivity() != null) openLink(getActivity().getIntent());
        if (CookieHandler.getDefault() == null) CookieHandler.setDefault(new CookieManager(null, CookiePolicy.ACCEPT_ALL));
        io.execute(() -> {
            try {
                YoutubeDL.getInstance().init(getContext());
                FFmpeg.getInstance().init(getContext());
            } catch (Throwable e) {
                ytdlpError = String.valueOf(e.getMessage());
                log(getContext(), "yt-dlp init failed " + e);
            } finally {
                ytdlpReady.countDown();
            }
        });
    }

    /** echo://link?host=…&code=… (the QR code of Echo for Windows) goes to Settings → Connect to PC. */
    private void openLink(Intent intent) {
        Uri data = intent == null ? null : intent.getData();
        if (data == null || !"echo".equals(data.getScheme()) || !"link".equals(data.getHost())) return;
        JSObject e = new JSObject();
        e.put("url", data.toString());
        notifyListeners("openLink", e, true);
        intent.setData(null);
    }

    static void log(Context context, String message) {
        try (FileWriter w = new FileWriter(new File(Dirs.logs(context), "echo.log"), true)) {
            w.write("[" + new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.ROOT).format(new Date()) + "] " + message + "\n");
        } catch (IOException ignored) { }
    }

    static void mediaAction(String action, Double seekTime) {
        EchoPlugin p = current;
        if (p == null) return;
        JSObject data = new JSObject();
        data.put("action", action);
        if (seekTime != null) data.put("seekTime", seekTime);
        p.notifyListeners("mediaAction", data);
    }

    static void emit(String event, JSObject data) {
        EchoPlugin p = current;
        if (p != null) p.notifyListeners(event, data);
    }

    private interface Work { void run() throws Exception; }

    private void background(PluginCall call, Work work) {
        io.execute(() -> {
            try { work.run(); }
            catch (Throwable e) {
                log(getContext(), call.getMethodName() + " failed: " + e);
                call.reject(e.getMessage() != null ? e.getMessage() : e.toString());
            }
        });
    }

    // MARK: Echo Share (playlists, songs, albums and artists to another Echo)

    private static volatile String pendingShareLink;

    @Override
    protected void handleOnNewIntent(Intent intent) {
        super.handleOnNewIntent(intent);
        openLink(intent);
        String auth = authLink(intent);
        if (auth != null) {
            pendingAuthLink = auth;
            JSObject a = new JSObject();
            a.put("url", auth);
            notifyListeners("authCallback", a);
            return;
        }
        String link = shareLink(intent);
        if (link == null) return;
        JSObject data = new JSObject();
        data.put("url", link);
        notifyListeners("shareLink", data);
    }

    /** An echo://share link the app was opened with (the camera app scanned Echo's QR code). */
    static String shareLink(Intent intent) {
        if (intent == null || intent.getData() == null) return null;
        Uri uri = intent.getData();
        if (!"echo".equalsIgnoreCase(uri.getScheme()) || !"share".equalsIgnoreCase(uri.getHost())) return null;
        return uri.toString();
    }

    // MARK: Echo Online (Google/Apple sign-in returns to echo://auth-callback#access_token=…)

    private static volatile String pendingAuthLink;

    static String authLink(Intent intent) {
        if (intent == null || intent.getData() == null) return null;
        Uri uri = intent.getData();
        if (!"echo".equalsIgnoreCase(uri.getScheme()) || !"auth-callback".equalsIgnoreCase(uri.getHost())) return null;
        return uri.toString();
    }

    @PluginMethod
    public void onlinePending(PluginCall call) {
        String link = pendingAuthLink;
        if (link == null && getActivity() != null) {
            link = authLink(getActivity().getIntent());
            if (link != null) getActivity().setIntent(new Intent(Intent.ACTION_MAIN));
        }
        pendingAuthLink = null;
        JSObject r = new JSObject();
        if (link != null) r.put("url", link);
        call.resolve(r);
    }

    /** A live room's song, ready to go online: as it is, or as AAC 256 kbps when it is lossless. */
    @PluginMethod
    public void onlinePrepareAudio(PluginCall call) {
        String file = call.getString("file");
        if (file == null) { call.reject("No file"); return; }
        background(call, () -> {
            OnlineAudio.Prepared prepared = OnlineAudio.prepare(getContext(), new File(file));
            JSObject r = new JSObject();
            r.put("file", prepared.file.getAbsolutePath());
            r.put("ext", prepared.ext);
            r.put("mime", prepared.mime);
            r.put("temporary", prepared.temporary);
            call.resolve(r);
        });
    }

    @PluginMethod
    public void onlineDiscardAudio(PluginCall call) {
        String file = call.getString("file");
        if (file != null) OnlineAudio.discard(getContext(), new File(file));
        call.resolve();
    }

    @PluginMethod
    public void sharePending(PluginCall call) {
        String link = pendingShareLink;
        if (link == null && getActivity() != null) {
            link = shareLink(getActivity().getIntent());
            // The launch intent is handled once.
            if (link != null) getActivity().setIntent(new Intent(Intent.ACTION_MAIN));
        }
        pendingShareLink = null;
        JSObject r = new JSObject();
        if (link != null) r.put("url", link);
        call.resolve(r);
    }

    @PluginMethod
    public void shareStart(PluginCall call) {
        background(call, () -> {
            List<EchoShare.Entry> entries = new ArrayList<>();
            JSArray files = call.getArray("files", new JSArray());
            for (int i = 0; i < files.length(); i++) {
                JSONObject f = files.getJSONObject(i);
                String ext = f.optString("ext", "");
                entries.add(new EchoShare.Entry(new File(f.getString("file")), ext, f.has("artwork") ? f.optString("artwork") : null));
            }
            Map<String, Object> host = EchoShare.start(getContext(), call.getString("list", "{}"), entries, call.getString("code", "000000"), (count) -> {
                JSObject p = new JSObject();
                p.put("count", count);
                notifyListeners("shareSent", p);
            });
            JSObject r = new JSObject();
            JSArray addresses = new JSArray();
            for (Object a : (List<?>) host.get("addresses")) addresses.put(String.valueOf(a));
            r.put("addresses", addresses);
            r.put("port", host.get("port"));
            r.put("token", host.get("token"));
            call.resolve(r);
        });
    }

    @PluginMethod
    public void shareStop(PluginCall call) {
        EchoShare.stop(getContext());
        call.resolve();
    }

    @PluginMethod
    public void shareFind(PluginCall call) {
        background(call, () -> {
            Map<String, Object> host = EchoShare.find(getContext(), call.getString("code", ""), call.getInt("timeout", 8000));
            JSObject r = new JSObject();
            if (host != null) {
                JSObject h = new JSObject();
                JSArray addresses = new JSArray();
                for (Object a : (List<?>) host.get("addresses")) addresses.put(String.valueOf(a));
                h.put("addresses", addresses);
                h.put("port", host.get("port"));
                h.put("token", host.get("token"));
                r.put("host", h);
            }
            call.resolve(r);
        });
    }

    @PluginMethod
    public void shareReceive(PluginCall call) {
        background(call, () -> {
            String id = call.getString("id", "");
            File file = EchoShare.receive(call.getString("url"), Dirs.music(getContext()), Dirs.safeName(call.getString("baseName", "Echo"), "Echo"), (fraction) -> {
                JSObject p = new JSObject();
                p.put("id", id);
                p.put("fraction", fraction);
                notifyListeners("shareProgress", p);
            });
            // Tags and the embedded cover are read when the interface imports the file.
            JSObject r = new JSObject();
            r.put("file", file.getAbsolutePath());
            call.resolve(r);
        });
    }

    // MARK: Clipboard (the web view's clipboard API often reads nothing on Samsung phones)

    @PluginMethod
    public void clipboardRead(PluginCall call) {
        if (getActivity() == null) { call.resolve(new JSObject()); return; }
        getActivity().runOnUiThread(() -> {
            JSObject r = new JSObject();
            try {
                android.content.ClipboardManager clipboard = (android.content.ClipboardManager) getContext().getSystemService(Context.CLIPBOARD_SERVICE);
                android.content.ClipData clip = clipboard != null ? clipboard.getPrimaryClip() : null;
                // The primary clip is what was copied last, whatever the keyboard's clipboard history holds.
                if (clip != null) {
                    for (int i = 0; i < clip.getItemCount(); i++) {
                        CharSequence text = clip.getItemAt(i).coerceToText(getContext());
                        if (text != null && text.toString().trim().length() > 0) { r.put("text", text.toString()); break; }
                    }
                }
            } catch (Exception e) {
                log(getContext(), "clipboardRead failed: " + e);
            }
            call.resolve(r);
        });
    }

    @PluginMethod
    public void clipboardWrite(PluginCall call) {
        if (getActivity() == null) { call.reject("No activity"); return; }
        String text = call.getString("text", "");
        getActivity().runOnUiThread(() -> {
            try {
                android.content.ClipboardManager clipboard = (android.content.ClipboardManager) getContext().getSystemService(Context.CLIPBOARD_SERVICE);
                clipboard.setPrimaryClip(android.content.ClipData.newPlainText("Echo", text));
                call.resolve();
            } catch (Exception e) {
                call.reject(String.valueOf(e.getMessage()));
            }
        });
    }

    @PluginMethod
    public void shareText(PluginCall call) {
        if (getActivity() == null) { call.reject("No activity"); return; }
        Intent send = new Intent(Intent.ACTION_SEND);
        send.setType("text/plain");
        send.putExtra(Intent.EXTRA_TEXT, call.getString("text", ""));
        Intent chooser = Intent.createChooser(send, null);
        getActivity().runOnUiThread(() -> {
            try { getActivity().startActivity(chooser); call.resolve(); }
            catch (Exception e) { call.reject(String.valueOf(e.getMessage())); }
        });
    }

    @PluginMethod
    public void shareScan(PluginCall call) {
        if (getActivity() == null) { call.reject("No activity"); return; }
        try {
            com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions options = new com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions.Builder()
                .setBarcodeFormats(com.google.mlkit.vision.barcode.common.Barcode.FORMAT_QR_CODE)
                .enableAutoZoom()
                .build();
            com.google.mlkit.vision.codescanner.GmsBarcodeScanning.getClient(getActivity(), options).startScan()
                .addOnSuccessListener((barcode) -> {
                    JSObject r = new JSObject();
                    if (barcode.getRawValue() != null) r.put("value", barcode.getRawValue());
                    call.resolve(r);
                })
                .addOnCanceledListener(() -> call.resolve(new JSObject()))
                .addOnFailureListener((e) -> {
                    log(getContext(), "shareScan failed: " + e);
                    call.reject("share_scan_unavailable");
                });
        } catch (Throwable e) {
            log(getContext(), "shareScan failed: " + e);
            call.reject("share_scan_unavailable");
        }
    }

    // MARK: Store (small JSON documents)

    @PluginMethod
    public void storeLoadAll(PluginCall call) {
        background(call, () -> {
            JSObject entries = new JSObject();
            File[] files = Dirs.data(getContext()).listFiles();
            if (files != null) for (File f : files) {
                if (!f.getName().endsWith(".json")) continue;
                entries.put(f.getName().substring(0, f.getName().length() - 5), readText(f));
            }
            JSObject r = new JSObject();
            r.put("entries", entries);
            call.resolve(r);
        });
    }

    @PluginMethod
    public void storeSave(PluginCall call) {
        String key = call.getString("key", "");
        String value = call.getString("value", "null");
        if (!key.matches("[A-Za-z0-9_.-]+")) { call.reject("Invalid store key"); return; }
        background(call, () -> {
            File target = new File(Dirs.data(getContext()), key + ".json");
            File temp = new File(target.getPath() + ".tmp");
            try (FileOutputStream out = new FileOutputStream(temp)) {
                out.write(value.getBytes(StandardCharsets.UTF_8));
                out.getFD().sync();
            }
            if (!temp.renameTo(target)) throw new IOException("Could not save " + key);
            call.resolve();
        });
    }

    // MARK: Network

    @PluginMethod
    public void http(PluginCall call) {
        background(call, () -> {
            HttpURLConnection c = open(call.getString("url"), call.getObject("headers", new JSObject()), call.getInt("timeout", 25000));
            String method = call.getString("method", "GET");
            c.setRequestMethod(method);
            String body = call.getString("body");
            if (body != null && !method.equals("GET") && !method.equals("HEAD")) {
                c.setDoOutput(true);
                try (OutputStream out = c.getOutputStream()) { out.write(body.getBytes(StandardCharsets.UTF_8)); }
            }
            int status = c.getResponseCode();
            JSObject headers = new JSObject();
            for (Map.Entry<String, List<String>> e : c.getHeaderFields().entrySet()) {
                if (e.getKey() != null) headers.put(e.getKey().toLowerCase(Locale.ROOT), String.join(", ", e.getValue()));
            }
            InputStream in = status >= 400 ? c.getErrorStream() : c.getInputStream();
            byte[] data = in == null ? new byte[0] : readAll(in);
            JSObject r = new JSObject();
            r.put("status", status);
            r.put("url", c.getURL().toString());
            r.put("headers", headers);
            r.put("data", Base64.encodeToString(data, Base64.NO_WRAP));
            call.resolve(r);
        });
    }

    static HttpURLConnection open(String url, JSObject headers, int timeout) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setInstanceFollowRedirects(true);
        c.setConnectTimeout(Math.min(timeout, 20000));
        c.setReadTimeout(timeout);
        boolean ua = false;
        if (headers != null) {
            Iterator<String> keys = headers.keys();
            while (keys.hasNext()) {
                String k = keys.next();
                if (k.equalsIgnoreCase("user-agent")) ua = true;
                c.setRequestProperty(k, headers.getString(k));
            }
        }
        if (!ua) c.setRequestProperty("User-Agent", USER_AGENT);
        return c;
    }

    /** Downloads a URL to a file (podcast episodes), reporting progress as "downloadProgress". */
    @PluginMethod
    public void downloadFile(PluginCall call) {
        background(call, () -> {
            String id = call.getString("id", "");
            String url = call.getString("url");
            String name = Dirs.safeName(call.getString("name", "download"), "download");
            String folder = call.getString("folder", "tmp");
            File dir = "podcast".equals(folder) ? Dirs.podcasts(getContext()) : "music".equals(folder) ? Dirs.music(getContext()) : Dirs.tmp(getContext());
            File target = new File(dir, name);
            File temp = new File(target.getPath() + ".part");
            HttpURLConnection c = open(url, call.getObject("headers", null), 600000);
            int status = c.getResponseCode();
            if (status >= 400) throw new IOException("HTTP " + status);
            long total = c.getContentLengthLong();
            long got = 0, lastReport = 0;
            try (InputStream in = c.getInputStream(); FileOutputStream out = new FileOutputStream(temp)) {
                byte[] buf = new byte[64 * 1024];
                int n;
                while ((n = in.read(buf)) > 0) {
                    out.write(buf, 0, n);
                    got += n;
                    long now = System.currentTimeMillis();
                    if (total > 0 && now - lastReport > 250) {
                        lastReport = now;
                        JSObject p = new JSObject();
                        p.put("id", id);
                        p.put("fraction", (double) got / total);
                        notifyListeners("downloadProgress", p);
                    }
                }
            }
            if (target.exists()) target.delete();
            if (!temp.renameTo(target)) throw new IOException("Could not save the download");
            JSObject r = new JSObject();
            r.put("path", target.getAbsolutePath());
            call.resolve(r);
        });
    }

    /** Sends a file as the request body (Echo Link: a song to the PC). */
    @PluginMethod
    public void uploadFile(PluginCall call) {
        background(call, () -> {
            File file = new File(call.getString("path", ""));
            if (!file.isFile()) throw new IOException("Missing file");
            HttpURLConnection c = open(call.getString("url"), call.getObject("headers", new JSObject()), call.getInt("timeout", 600000));
            c.setRequestMethod(call.getString("method", "POST"));
            c.setDoOutput(true);
            c.setFixedLengthStreamingMode(file.length());
            c.setRequestProperty("Content-Type", "application/octet-stream");
            try (InputStream in = new FileInputStream(file); OutputStream out = c.getOutputStream()) {
                byte[] buf = new byte[64 * 1024];
                int n;
                while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            }
            int status = c.getResponseCode();
            InputStream in = status >= 400 ? c.getErrorStream() : c.getInputStream();
            JSObject r = new JSObject();
            r.put("status", status);
            r.put("text", in == null ? "" : new String(readAll(in), StandardCharsets.UTF_8));
            call.resolve(r);
        });
    }

    // MARK: App icon (activity aliases in AndroidManifest.xml; exactly one is enabled)

    static final String[] ICONS = { "classic", "waves", "forward", "ripple", "fade", "cassette", "play", "headphones", "valley", "vinyl", "notes", "pulse", "letter" };

    private ComponentName iconComponent(String id) {
        String cls = MainActivity.class.getPackage().getName() + ".Icon" + id.substring(0, 1).toUpperCase(Locale.ROOT) + id.substring(1);
        return new ComponentName(getContext(), cls);
    }

    private String currentIcon() {
        PackageManager pm = getContext().getPackageManager();
        for (String id : ICONS) {
            int state = pm.getComponentEnabledSetting(iconComponent(id));
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED || (state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && id.equals("classic"))) return id;
        }
        return "classic";
    }

    @PluginMethod
    public void appIcon(PluginCall call) {
        JSObject r = new JSObject();
        r.put("id", currentIcon());
        call.resolve(r);
    }

    @PluginMethod
    public void setAppIcon(PluginCall call) {
        String id = call.getString("id", "classic");
        if (!Arrays.asList(ICONS).contains(id)) { call.reject("Unknown icon"); return; }
        if (id.equals(currentIcon())) { call.resolve(); return; }
        PackageManager pm = getContext().getPackageManager();
        // The new icon first, so there is never a moment without one.
        pm.setComponentEnabledSetting(iconComponent(id), PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP);
        for (String other : ICONS) {
            if (!other.equals(id)) pm.setComponentEnabledSetting(iconComponent(other), PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP);
        }
        call.resolve();
    }

    // MARK: Files

    @PluginMethod
    public void exists(PluginCall call) {
        background(call, () -> {
            JSArray result = new JSArray();
            for (Object p : call.getArray("paths", new JSArray()).toList()) result.put(new File(String.valueOf(p)).isFile());
            JSObject r = new JSObject();
            r.put("result", result);
            call.resolve(r);
        });
    }

    /** Deletes files, but only inside Echo's own folders. */
    @PluginMethod
    public void deleteFiles(PluginCall call) {
        background(call, () -> {
            String music = Dirs.music(getContext()).getCanonicalPath();
            String podcasts = Dirs.podcasts(getContext()).getCanonicalPath();
            for (Object p : call.getArray("paths", new JSArray()).toList()) {
                File f = new File(String.valueOf(p));
                String path = f.getCanonicalPath();
                if (path.startsWith(music + File.separator) || path.startsWith(podcasts + File.separator)) f.delete();
            }
            call.resolve();
        });
    }

    @PluginMethod
    public void writeTempFile(PluginCall call) {
        background(call, () -> {
            File f = new File(Dirs.tmp(getContext()), Dirs.safeName(call.getString("name", "file"), "file"));
            try (FileOutputStream out = new FileOutputStream(f)) { out.write(Base64.decode(call.getString("data", ""), Base64.DEFAULT)); }
            JSObject r = new JSObject();
            r.put("path", f.getAbsolutePath());
            call.resolve(r);
        });
    }

    // MARK: Artwork

    @PluginMethod
    public void saveArtwork(PluginCall call) {
        background(call, () -> {
            byte[] data = null;
            if (call.getString("data") != null) data = Base64.decode(call.getString("data"), Base64.DEFAULT);
            else if (call.getString("path") != null) data = readBytes(call.getString("path"));
            else if (call.getString("url") != null) {
                HttpURLConnection c = open(call.getString("url"), null, 20000);
                if (c.getResponseCode() < 400) data = readAll(c.getInputStream());
            }
            JSObject r = new JSObject();
            r.put("ok", data != null && writeArtwork(getContext(), call.getString("id", ""), data));
            call.resolve(r);
        });
    }

    /** Stores a cover as a 1000px and a 300px square JPEG. */
    static boolean writeArtwork(Context context, String id, byte[] data) {
        if (!id.matches("[\\w-]+")) return false;
        Bitmap image = BitmapFactory.decodeByteArray(data, 0, data.length);
        if (image == null) return false;
        int w = image.getWidth(), h = image.getHeight();
        if (Math.abs(w - h) > 4) {
            int side = Math.min(w, h);
            image = Bitmap.createBitmap(image, (w - side) / 2, (h - side) / 2, side, side);
        }
        int side = image.getWidth();
        Bitmap large = side > 1000 ? Bitmap.createScaledBitmap(image, 1000, 1000, true) : image;
        Bitmap small = Bitmap.createScaledBitmap(image, Math.min(300, side), Math.min(300, side), true);
        try (FileOutputStream a = new FileOutputStream(Dirs.artworkFile(context, id, false));
             FileOutputStream b = new FileOutputStream(Dirs.artworkFile(context, id, true))) {
            large.compress(Bitmap.CompressFormat.JPEG, 90, a);
            small.compress(Bitmap.CompressFormat.JPEG, 86, b);
            return true;
        } catch (IOException e) {
            return false;
        }
    }

    @PluginMethod
    public void removeArtwork(PluginCall call) {
        String id = call.getString("id", "");
        if (id.matches("[\\w-]+")) {
            Dirs.artworkFile(getContext(), id, false).delete();
            Dirs.artworkFile(getContext(), id, true).delete();
        }
        call.resolve();
    }

    @PluginMethod
    public void copyArtwork(PluginCall call) {
        background(call, () -> {
            String from = call.getString("from", ""), to = call.getString("to", "");
            if (from.matches("[\\w-]+") && to.matches("[\\w-]+")) {
                for (boolean small : new boolean[] { false, true }) {
                    File src = Dirs.artworkFile(getContext(), from, small);
                    if (src.exists()) copy(src, Dirs.artworkFile(getContext(), to, small));
                }
            }
            call.resolve();
        });
    }

    @PluginMethod
    public void saveCover(PluginCall call) {
        background(call, () -> {
            String name = new File(call.getString("name", "cover.jpg")).getName();
            try (FileOutputStream out = new FileOutputStream(new File(Dirs.covers(getContext()), name))) {
                out.write(Base64.decode(call.getString("data", ""), Base64.DEFAULT));
            }
            JSObject r = new JSObject();
            r.put("name", name);
            call.resolve(r);
        });
    }

    @PluginMethod
    public void builtinCovers(PluginCall call) {
        JSArray list = new JSArray();
        try {
            String[] names = getContext().getAssets().list("public/covers");
            if (names != null) { java.util.Arrays.sort(names); for (String n : names) if (n.endsWith(".jpg")) list.put(n); }
        } catch (IOException ignored) { }
        JSObject r = new JSObject();
        r.put("names", list);
        call.resolve(r);
    }

    // MARK: Picking and importing music

    @PluginMethod
    public void pickAudio(PluginCall call) {
        boolean folder = call.getBoolean("folder", false);
        Intent intent;
        if (folder) {
            intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
        } else {
            intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("audio/*");
            intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
        }
        startActivityForResult(call, intent, folder ? "onPickedFolder" : "onPickedFiles");
    }

    @ActivityCallback
    private void onPickedFiles(PluginCall call, ActivityResult result) {
        JSArray uris = new JSArray();
        Intent data = result.getData();
        if (result.getResultCode() == Activity.RESULT_OK && data != null) {
            if (data.getClipData() != null) {
                for (int i = 0; i < data.getClipData().getItemCount(); i++) uris.put(data.getClipData().getItemAt(i).getUri().toString());
            } else if (data.getData() != null) uris.put(data.getData().toString());
        }
        JSObject r = new JSObject();
        r.put("uris", uris);
        call.resolve(r);
    }

    @ActivityCallback
    private void onPickedFolder(PluginCall call, ActivityResult result) {
        Intent data = result.getData();
        if (result.getResultCode() != Activity.RESULT_OK || data == null || data.getData() == null) {
            JSObject r = new JSObject();
            r.put("uris", new JSArray());
            call.resolve(r);
            return;
        }
        Uri tree = data.getData();
        background(call, () -> {
            JSArray uris = new JSArray();
            walk(tree, DocumentsContract.getTreeDocumentId(tree), uris, 0);
            JSObject r = new JSObject();
            r.put("uris", uris);
            call.resolve(r);
        });
    }

    private void walk(Uri tree, String docId, JSArray out, int depth) {
        if (depth > 8) return;
        Uri children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId);
        String[] cols = { DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE };
        try (Cursor c = getContext().getContentResolver().query(children, cols, null, null, null)) {
            if (c == null) return;
            while (c.moveToNext()) {
                String id = c.getString(0), name = c.getString(1), mime = c.getString(2);
                if (DocumentsContract.Document.MIME_TYPE_DIR.equals(mime)) walk(tree, id, out, depth + 1);
                else if ((mime != null && mime.startsWith("audio/")) || isAudio(name)) out.put(DocumentsContract.buildDocumentUriUsingTree(tree, id).toString());
            }
        }
    }

    static boolean isAudio(String name) {
        String ext = Dirs.extension(name);
        for (String e : AUDIO_EXTENSIONS) if (e.equals(ext)) return true;
        return false;
    }

    private String displayName(Uri uri) {
        if ("file".equals(uri.getScheme())) return new File(uri.getPath()).getName();
        try (Cursor c = getContext().getContentResolver().query(uri, new String[] { OpenableColumns.DISPLAY_NAME }, null, null, null)) {
            if (c != null && c.moveToFirst()) return c.getString(0);
        } catch (Exception ignored) { }
        String last = uri.getLastPathSegment();
        return last == null ? "audio" : new File(last).getName();
    }

    private static Uri toUri(String source) {
        return source.startsWith("content:") || source.startsWith("file:") ? Uri.parse(source) : Uri.fromFile(new File(source));
    }

    /** Tags of a picked document or a file path. */
    @PluginMethod
    public void readTags(PluginCall call) {
        background(call, () -> {
            String source = call.getString("source", "");
            Uri uri = toUri(source);
            MediaMetadataRetriever m = new MediaMetadataRetriever();
            try {
                if ("file".equals(uri.getScheme())) m.setDataSource(uri.getPath());
                else m.setDataSource(getContext(), uri);
                JSObject r = new JSObject();
                r.put("name", displayName(uri));
                put(r, "title", m.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE));
                put(r, "artist", m.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST));
                put(r, "album", m.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM));
                put(r, "albumArtist", m.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST));
                put(r, "genre", m.extractMetadata(MediaMetadataRetriever.METADATA_KEY_GENRE));
                put(r, "year", m.extractMetadata(MediaMetadataRetriever.METADATA_KEY_YEAR));
                put(r, "track", m.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER));
                put(r, "disc", m.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DISC_NUMBER));
                put(r, "duration", m.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION));
                put(r, "bitrate", m.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE));
                r.put("hasPicture", m.getEmbeddedPicture() != null);
                call.resolve(r);
            } finally {
                try { m.release(); } catch (Exception ignored) { }
            }
        });
    }

    private static void put(JSObject o, String key, String value) {
        if (value != null && !value.trim().isEmpty()) o.put(key, value.trim());
    }

    /** Copies a picked song into Echo's music folder (or keeps a file path) and stores its embedded cover. */
    @PluginMethod
    public void importFile(PluginCall call) {
        background(call, () -> {
            String source = call.getString("source", "");
            String id = call.getString("id", "");
            String base = Dirs.safeName(call.getString("baseName", "Echo"), "Echo");
            Uri uri = toUri(source);
            String name = displayName(uri);
            String ext = Dirs.extension(name);
            if (ext.isEmpty()) ext = ".mp3";
            File dest;
            File music = Dirs.music(getContext());
            if ("file".equals(uri.getScheme()) && new File(uri.getPath()).getCanonicalPath().startsWith(music.getCanonicalPath() + File.separator)) {
                dest = new File(uri.getPath());
            } else {
                dest = Dirs.unique(music, base, ext);
                try (InputStream in = getContext().getContentResolver().openInputStream(uri); OutputStream out = new FileOutputStream(dest)) {
                    if (in == null) throw new IOException("Cannot open " + name);
                    pipe(in, out);
                }
            }
            boolean art = false;
            MediaMetadataRetriever m = new MediaMetadataRetriever();
            try {
                m.setDataSource(dest.getAbsolutePath());
                byte[] picture = m.getEmbeddedPicture();
                if (picture != null) art = writeArtwork(getContext(), id, picture);
            } catch (Exception ignored) {
            } finally {
                try { m.release(); } catch (Exception ignored) { }
            }
            JSObject r = new JSObject();
            r.put("file", dest.getAbsolutePath());
            r.put("artwork", art);
            call.resolve(r);
        });
    }

    @PluginMethod
    public void pickImage(PluginCall call) {
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*");
        startActivityForResult(call, intent, "onPickedImage");
    }

    @ActivityCallback
    private void onPickedImage(PluginCall call, ActivityResult result) {
        Intent data = result.getData();
        if (result.getResultCode() != Activity.RESULT_OK || data == null || data.getData() == null) { call.resolve(new JSObject()); return; }
        Uri uri = data.getData();
        background(call, () -> {
            // Saved as a JPEG: the media server only serves known image types, and photos
            // can be HEIC, which the web view cannot read.
            long stamp = System.currentTimeMillis();
            File raw = new File(Dirs.tmp(getContext()), "picked-" + stamp + ".raw");
            try (InputStream in = getContext().getContentResolver().openInputStream(uri); OutputStream out = new FileOutputStream(raw)) {
                if (in == null) throw new IOException("Cannot open image");
                pipe(in, out);
            }
            File f = new File(Dirs.tmp(getContext()), "picked-" + stamp + ".jpg");
            try {
                BitmapFactory.Options bounds = new BitmapFactory.Options();
                bounds.inJustDecodeBounds = true;
                BitmapFactory.decodeFile(raw.getAbsolutePath(), bounds);
                int sample = 1;
                while (Math.max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 2048) sample *= 2;
                BitmapFactory.Options options = new BitmapFactory.Options();
                options.inSampleSize = sample;
                Bitmap bitmap = BitmapFactory.decodeFile(raw.getAbsolutePath(), options);
                if (bitmap == null) throw new IOException("Unsupported image");
                try (OutputStream out = new FileOutputStream(f)) { bitmap.compress(Bitmap.CompressFormat.JPEG, 92, out); }
                bitmap.recycle();
            } finally {
                //noinspection ResultOfMethodCallIgnored
                raw.delete();
            }
            JSObject r = new JSObject();
            r.put("path", f.getAbsolutePath());
            call.resolve(r);
        });
    }

    // MARK: yt-dlp

    private void awaitYtdlp() throws Exception {
        ytdlpReady.await();
        if (ytdlpError != null) throw new Exception("yt-dlp: " + ytdlpError);
    }

    @PluginMethod
    public void ytdlpStatus(PluginCall call) {
        background(call, () -> {
            awaitYtdlp();
            JSObject r = new JSObject();
            r.put("version", YoutubeDL.getInstance().version(getContext()));
            call.resolve(r);
        });
    }

    @PluginMethod
    public void ytdlpUpdate(PluginCall call) {
        background(call, () -> {
            awaitYtdlp();
            YoutubeDL.UpdateStatus status = YoutubeDL.getInstance().updateYoutubeDL(getContext(), YoutubeDL.UpdateChannel._STABLE);
            JSObject r = new JSObject();
            r.put("status", status == null ? "" : status.name());
            r.put("version", YoutubeDL.getInstance().version(getContext()));
            call.resolve(r);
        });
    }

    /** Runs yt-dlp with the given arguments; progress arrives as "ytdlpProgress" events. */
    @PluginMethod
    public void ytdlpRun(PluginCall call) {
        background(call, () -> {
            awaitYtdlp();
            String id = call.getString("id", "echo-" + System.nanoTime());
            List<Object> raw = call.getArray("args", new JSArray()).toList();
            List<String> args = new ArrayList<>();
            for (Object a : raw) args.add(String.valueOf(a));
            if (args.isEmpty()) throw new Exception("No arguments");
            YoutubeDLRequest request = new YoutubeDLRequest(args.get(0));
            request.addCommands(args.subList(1, args.size()));
            JSObject r = new JSObject();
            // yt-dlp, Python and FFmpeg start from this thread and inherit its priority:
            // in the background they never take the processor away from the interface.
            int priority = Process.getThreadPriority(Process.myTid());
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND);
            // yt-dlp prints a line many times a second; every event crosses into the web view
            // on its main thread. Only real changes go across, at most four times a second.
            final float[] sent = { -1f };
            final long[] sentAt = { 0L };
            try {
                YoutubeDLResponse response = YoutubeDL.getInstance().execute(request, id, (progress, eta, line) -> {
                    long now = System.currentTimeMillis();
                    boolean finished = progress >= 100f && sent[0] < 100f;
                    if (!finished && (progress < 0f || progress == sent[0] || now - sentAt[0] < 250)) return Unit.INSTANCE;
                    sent[0] = progress;
                    sentAt[0] = now;
                    JSObject p = new JSObject();
                    p.put("id", id);
                    p.put("progress", progress);
                    p.put("line", line);
                    notifyListeners("ytdlpProgress", p);
                    return Unit.INSTANCE;
                });
                r.put("exitCode", response.getExitCode());
                r.put("out", response.getOut());
                r.put("err", response.getErr());
            } catch (YoutubeDL.CanceledException e) {
                r.put("exitCode", -2);
                r.put("out", "");
                r.put("err", "cancelled");
            } catch (com.yausername.youtubedl_android.YoutubeDLException e) {
                r.put("exitCode", 1);
                r.put("out", "");
                r.put("err", String.valueOf(e.getMessage()));
            } finally {
                Process.setThreadPriority(priority);
            }
            call.resolve(r);
        });
    }

    @PluginMethod
    public void ytdlpCancel(PluginCall call) {
        try { YoutubeDL.getInstance().destroyProcessById(call.getString("id", "")); } catch (Exception ignored) { }
        call.resolve();
    }

    // MARK: App

    @PluginMethod
    public void info(PluginCall call) {
        JSObject r = new JSObject();
        String version = "1.0";
        try { version = getContext().getPackageManager().getPackageInfo(getContext().getPackageName(), 0).versionName; } catch (Exception ignored) { }
        r.put("version", version);
        r.put("dataPath", getContext().getFilesDir().getAbsolutePath());
        r.put("musicFolder", Dirs.music(getContext()).getAbsolutePath());
        r.put("podcastFolder", Dirs.podcasts(getContext()).getAbsolutePath());
        r.put("locale", Locale.getDefault().toLanguageTag());
        r.put("android", Build.VERSION.RELEASE);
        r.put("device", Build.MANUFACTURER + " " + Build.MODEL);
        call.resolve(r);
    }

    @PluginMethod
    public void openExternal(PluginCall call) {
        String url = call.getString("url", "");
        if (url.matches("^https?://.*")) {
            Intent i = new Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            try { getContext().startActivity(i); } catch (Exception e) { call.reject("No app can open this link"); return; }
        }
        call.resolve();
    }

    @PluginMethod
    public void notify(PluginCall call) {
        Context c = getContext();
        NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel("general") == null) {
            nm.createNotificationChannel(new NotificationChannel("general", c.getString(R.string.channel_general), NotificationManager.IMPORTANCE_DEFAULT));
        }
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(c, "android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
            call.resolve();
            return;
        }
        Intent open = new Intent(c, MainActivity.class).setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        NotificationCompat.Builder b = new NotificationCompat.Builder(c, "general")
            .setSmallIcon(R.drawable.ic_stat_echo)
            .setContentTitle(call.getString("title", "Echo"))
            .setContentText(call.getString("body", ""))
            .setStyle(new NotificationCompat.BigTextStyle().bigText(call.getString("body", "")))
            .setAutoCancel(true)
            .setContentIntent(PendingIntent.getActivity(c, 0, open, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT));
        try { NotificationManagerCompat.from(c).notify((int) (System.currentTimeMillis() % 100000) + 10, b.build()); } catch (SecurityException ignored) { }
        call.resolve();
    }

    @PluginMethod
    public void systemBars(PluginCall call) {
        boolean lightContent = call.getBoolean("light", true);
        getActivity().runOnUiThread(() -> {
            if (getActivity() instanceof MainActivity) ((MainActivity) getActivity()).setLightBars(!lightContent);
        });
        call.resolve();
    }

    @PluginMethod
    public void insets(PluginCall call) {
        JSObject r = new JSObject();
        if (getActivity() instanceof MainActivity) {
            int[] i = ((MainActivity) getActivity()).insets();
            r.put("top", i[0]); r.put("bottom", i[1]); r.put("left", i[2]); r.put("right", i[3]);
        }
        call.resolve(r);
    }

    @PluginMethod
    public void minimize(PluginCall call) {
        getActivity().runOnUiThread(() -> getActivity().moveTaskToBack(true));
        call.resolve();
    }

    @PluginMethod
    public void clearCache(PluginCall call) {
        background(call, () -> {
            Dirs.deleteRecursive(Dirs.tmp(getContext()));
            getActivity().runOnUiThread(() -> getBridge().getWebView().clearCache(true));
            call.resolve();
        });
    }

    @PluginMethod
    public void appendLog(PluginCall call) {
        log(getContext(), call.getString("line", ""));
        call.resolve();
    }

    @PluginMethod
    public void readLog(PluginCall call) {
        background(call, () -> {
            String text = "";
            File f = new File(Dirs.logs(getContext()), "echo.log");
            if (f.exists()) text = readText(f);
            if (text.length() > 20000) text = text.substring(text.length() - 20000);
            JSObject r = new JSObject();
            r.put("text", text);
            call.resolve(r);
        });
    }

    // MARK: Media controls

    @PluginMethod
    public void mediaUpdate(PluginCall call) {
        PlaybackService.State s = new PlaybackService.State();
        PlaybackService.State old = PlaybackService.state;
        s.hasSong = call.getBoolean("hasSong", false);
        s.playing = call.getBoolean("playing", false);
        s.title = call.getString("title", "");
        s.artist = call.getString("artist", "");
        s.album = call.getString("album", "");
        s.durationMs = (long) (call.getDouble("duration", 0.0) * 1000);
        s.positionMs = (long) (call.getDouble("position", 0.0) * 1000);
        s.rate = call.getFloat("rate", 1f);
        String art = call.getString("artwork");
        if (art != null && !art.isEmpty()) {
            try {
                byte[] bytes = Base64.decode(art.contains(",") ? art.substring(art.indexOf(',') + 1) : art, Base64.DEFAULT);
                s.artwork = BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
            } catch (Exception ignored) { }
        } else if (call.getBoolean("keepArtwork", false)) {
            s.artwork = old.artwork;
        }
        PlaybackService.update(getContext(), s);
        call.resolve();
    }

    @PluginMethod
    public void mediaStop(PluginCall call) {
        PlaybackService.stop(getContext());
        call.resolve();
    }

    // MARK: Backup (.echobackup: the same zip as Echo for Windows)

    private boolean backupMusic;

    @PluginMethod
    public void backupCreate(PluginCall call) {
        backupMusic = call.getBoolean("includeMusic", false);
        String stamp = new SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).format(new Date());
        Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/octet-stream").putExtra(Intent.EXTRA_TITLE, "Echo " + stamp + ".echobackup");
        startActivityForResult(call, intent, "onBackupTarget");
    }

    @ActivityCallback
    private void onBackupTarget(PluginCall call, ActivityResult result) {
        Intent data = result.getData();
        if (result.getResultCode() != Activity.RESULT_OK || data == null || data.getData() == null) { call.resolve(new JSObject()); return; }
        Uri target = data.getData();
        boolean includeMusic = backupMusic;
        background(call, () -> {
            Context c = getContext();
            JSONObject library = readJSON(new File(Dirs.data(c), "library.json"));
            JSONArray songs = library != null && library.has("songs") ? library.getJSONArray("songs") : new JSONArray();
            JSONArray playlists = readJSONArray(new File(Dirs.data(c), "playlists.json"));
            List<File[]> entries = new ArrayList<>();
            List<String> names = new ArrayList<>();
            File[] data1 = Dirs.data(c).listFiles();
            if (data1 != null) for (File f : data1) if (f.getName().endsWith(".json")) { entries.add(new File[] { f }); names.add("data/" + f.getName()); }
            File[] art = Dirs.artwork(c).listFiles();
            if (art != null) for (File f : art) { entries.add(new File[] { f }); names.add("artwork/" + f.getName()); }
            File[] covers = Dirs.covers(c).listFiles();
            if (covers != null) for (File f : covers) { entries.add(new File[] { f }); names.add("covers/" + f.getName()); }
            JSONObject files = new JSONObject();
            int musicFiles = 0;
            if (includeMusic) {
                for (int i = 0; i < songs.length(); i++) {
                    JSONObject song = songs.getJSONObject(i);
                    File f = new File(song.optString("file"));
                    if (!f.isFile()) continue;
                    entries.add(new File[] { f });
                    names.add("music/" + song.getString("id") + Dirs.extension(f.getName()));
                    files.put(song.getString("id"), f.getName());
                    musicFiles++;
                }
            }
            long total = 0;
            for (File[] e : entries) total += e[0].length();
            JSONObject manifest = new JSONObject();
            manifest.put("songs", songs.length());
            manifest.put("playlists", playlists.length());
            manifest.put("musicFiles", musicFiles);
            manifest.put("createdAt", System.currentTimeMillis());
            manifest.put("app", "Echo for Android");
            manifest.put("files", files);
            long written = 0;
            try (OutputStream raw = c.getContentResolver().openOutputStream(target); ZipOutputStream zip = new ZipOutputStream(raw)) {
                if (raw == null) throw new IOException("Cannot write the backup");
                byte[] buf = new byte[64 * 1024];
                for (int i = 0; i < entries.size(); i++) {
                    File f = entries.get(i)[0];
                    String name = names.get(i);
                    boolean store = !name.startsWith("data/");
                    ZipEntry entry = new ZipEntry(name);
                    if (store) {
                        entry.setMethod(ZipEntry.STORED);
                        entry.setSize(f.length());
                        entry.setCompressedSize(f.length());
                        entry.setCrc(crc(f));
                    }
                    zip.putNextEntry(entry);
                    try (InputStream in = new FileInputStream(f)) {
                        int n;
                        while ((n = in.read(buf)) > 0) { zip.write(buf, 0, n); written += n; }
                    }
                    zip.closeEntry();
                    if (total > 0) progress("backupProgress", Math.min(0.99, (double) written / total));
                }
                zip.putNextEntry(new ZipEntry("manifest.json"));
                zip.write(manifest.toString().getBytes(StandardCharsets.UTF_8));
                zip.closeEntry();
            }
            progress("backupProgress", 1);
            JSObject r = new JSObject();
            r.put("summary", JSObject.fromJSONObject(manifest));
            r.put("path", target.toString());
            call.resolve(r);
        });
    }

    @PluginMethod
    public void backupPick(PluginCall call) {
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");
        startActivityForResult(call, intent, "onBackupPicked");
    }

    @ActivityCallback
    private void onBackupPicked(PluginCall call, ActivityResult result) {
        Intent data = result.getData();
        if (result.getResultCode() != Activity.RESULT_OK || data == null || data.getData() == null) { call.resolve(new JSObject()); return; }
        Uri uri = data.getData();
        background(call, () -> {
            JSONObject manifest = null;
            try (InputStream in = getContext().getContentResolver().openInputStream(uri); ZipInputStream zip = new ZipInputStream(in)) {
                ZipEntry e;
                while ((e = zip.getNextEntry()) != null) {
                    if (e.getName().equals("manifest.json")) { manifest = new JSONObject(new String(readAll(zip), StandardCharsets.UTF_8)); break; }
                }
            }
            if (manifest == null) throw new Exception("backup_invalid");
            JSObject r = new JSObject();
            r.put("path", uri.toString());
            r.put("summary", JSObject.fromJSONObject(manifest));
            call.resolve(r);
        });
    }

    /** Restores right away: documents, artwork, covers and music; songs point to their new files. */
    @PluginMethod
    public void backupRestore(PluginCall call) {
        background(call, () -> {
            Context c = getContext();
            Uri uri = Uri.parse(call.getString("path", ""));
            File staging = new File(c.getCacheDir(), "restore-staging");
            Dirs.deleteRecursive(staging);
            Dirs.ensure(staging);
            long size = 0;
            try (Cursor cur = c.getContentResolver().query(uri, new String[] { OpenableColumns.SIZE }, null, null, null)) {
                if (cur != null && cur.moveToFirst()) size = cur.getLong(0);
            } catch (Exception ignored) { }
            long read = 0;
            try (InputStream in = c.getContentResolver().openInputStream(uri); ZipInputStream zip = new ZipInputStream(in)) {
                ZipEntry e;
                byte[] buf = new byte[64 * 1024];
                while ((e = zip.getNextEntry()) != null) {
                    String name = e.getName();
                    if (name.contains("..") || !name.matches("^(data|artwork|covers|music)/[^/\\\\]+$|^manifest\\.json$")) continue;
                    File dest = new File(staging, name);
                    Dirs.ensure(dest.getParentFile());
                    try (OutputStream out = new FileOutputStream(dest)) {
                        int n;
                        while ((n = zip.read(buf)) > 0) { out.write(buf, 0, n); read += n; }
                    }
                    if (size > 0) progress("backupProgress", Math.min(0.95, (double) read / size));
                }
            }
            File manifestFile = new File(staging, "manifest.json");
            if (!manifestFile.exists()) throw new Exception("backup_invalid");
            JSONObject manifest = new JSONObject(readText(manifestFile));
            File[] targets = { Dirs.data(c), Dirs.artwork(c), Dirs.covers(c) };
            String[] folders = { "data", "artwork", "covers" };
            for (int i = 0; i < folders.length; i++) {
                File from = new File(staging, folders[i]);
                if (!from.isDirectory()) continue;
                Dirs.deleteRecursive(targets[i]);
                Dirs.ensure(targets[i]);
                File[] list = from.listFiles();
                if (list != null) for (File f : list) move(f, new File(targets[i], f.getName()));
            }
            File libraryFile = new File(Dirs.data(c), "library.json");
            JSONObject library = readJSON(libraryFile);
            File musicDir = new File(staging, "music");
            JSONObject files = manifest.optJSONObject("files");
            if (library != null && library.has("songs")) {
                JSONArray songs = library.getJSONArray("songs");
                File[] staged = musicDir.listFiles();
                for (int i = 0; i < songs.length(); i++) {
                    JSONObject song = songs.getJSONObject(i);
                    String id = song.getString("id");
                    if (staged == null) break;
                    for (File f : staged) {
                        if (!f.getName().startsWith(id)) continue;
                        String original = files != null ? files.optString(id, f.getName()) : f.getName();
                        original = original.replace('\\', '/');
                        original = original.substring(original.lastIndexOf('/') + 1);
                        String ext = Dirs.extension(original);
                        String base = ext.isEmpty() ? original : original.substring(0, original.length() - ext.length());
                        File dest = Dirs.unique(Dirs.music(c), Dirs.safeName(base, id), ext.isEmpty() ? Dirs.extension(f.getName()) : ext);
                        move(f, dest);
                        song.put("file", dest.getAbsolutePath());
                        break;
                    }
                }
                try (FileOutputStream out = new FileOutputStream(libraryFile)) { out.write(library.toString().getBytes(StandardCharsets.UTF_8)); }
            }
            Dirs.deleteRecursive(staging);
            progress("backupProgress", 1);
            call.resolve();
        });
    }

    private void progress(String event, double fraction) {
        JSObject p = new JSObject();
        p.put("fraction", fraction);
        notifyListeners(event, p);
    }

    // MARK: Helpers

    static byte[] readAll(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        pipe(in, out);
        return out.toByteArray();
    }

    static void pipe(InputStream in, OutputStream out) throws IOException {
        byte[] buf = new byte[64 * 1024];
        int n;
        while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
    }

    static byte[] readBytes(String path) throws IOException {
        try (InputStream in = new FileInputStream(path)) { return readAll(in); }
    }

    static String readText(File f) throws IOException {
        return new String(readBytes(f.getPath()), StandardCharsets.UTF_8);
    }

    static JSONObject readJSON(File f) {
        try { return new JSONObject(readText(f)); } catch (Exception e) { return null; }
    }

    static JSONArray readJSONArray(File f) {
        try { return new JSONArray(readText(f)); } catch (Exception e) { return new JSONArray(); }
    }

    static void copy(File from, File to) throws IOException {
        try (InputStream in = new FileInputStream(from); OutputStream out = new FileOutputStream(to)) { pipe(in, out); }
    }

    static void move(File from, File to) throws IOException {
        if (!from.renameTo(to)) { copy(from, to); from.delete(); }
    }

    static long crc(File f) throws IOException {
        java.util.zip.CRC32 crc = new java.util.zip.CRC32();
        try (InputStream in = new FileInputStream(f)) {
            byte[] buf = new byte[64 * 1024];
            int n;
            while ((n = in.read(buf)) > 0) crc.update(buf, 0, n);
        }
        return crc.getValue();
    }
}
