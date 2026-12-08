package com.echomusic.android;

import android.content.Context;
import android.net.Uri;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import com.getcapacitor.Bridge;
import com.getcapacitor.BridgeWebViewClient;
import java.io.File;
import java.io.FileInputStream;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

/**
 * Echo's media URLs, the Android counterpart of the echo:// protocol on Windows:
 *   https://localhost/_echo/file/<path>        an audio or image file, with byte ranges
 *   https://localhost/_echo/art/<id>/<size>    a song's cover
 *   https://localhost/_echo/cover/<name>       a playlist cover (own or built in)
 *   https://localhost/_echo/remote/?u=<url>    a remote stream, same-origin so Web Audio can use it
 */
public class MediaServer extends BridgeWebViewClient {
    static final String PREFIX = "/_echo/";
    private static final Map<String, String> MIME = new HashMap<>();
    static {
        MIME.put(".mp3", "audio/mpeg"); MIME.put(".m4a", "audio/mp4"); MIME.put(".mp4", "audio/mp4"); MIME.put(".aac", "audio/aac");
        MIME.put(".flac", "audio/flac"); MIME.put(".wav", "audio/wav"); MIME.put(".ogg", "audio/ogg"); MIME.put(".opus", "audio/ogg");
        MIME.put(".webm", "audio/webm"); MIME.put(".wma", "audio/x-ms-wma"); MIME.put(".aif", "audio/aiff"); MIME.put(".aiff", "audio/aiff");
        MIME.put(".3gp", "audio/3gpp"); MIME.put(".amr", "audio/amr");
        MIME.put(".jpg", "image/jpeg"); MIME.put(".jpeg", "image/jpeg"); MIME.put(".png", "image/png"); MIME.put(".webp", "image/webp");
    }

    private final Context context;

    public MediaServer(Bridge bridge) {
        super(bridge);
        this.context = bridge.getContext();
    }

    @Override
    public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
        Uri url = request.getUrl();
        String path = url.getEncodedPath();
        if ("localhost".equals(url.getHost()) && path != null && path.startsWith(PREFIX)) {
            try {
                return handle(url, path.substring(PREFIX.length()), request.getRequestHeaders());
            } catch (Exception e) {
                EchoPlugin.log(context, "media error " + url + " " + e);
                return text(500, "Error");
            }
        }
        return super.shouldInterceptRequest(view, request);
    }

    private WebResourceResponse handle(Uri url, String rest, Map<String, String> headers) throws IOException {
        String range = header(headers, "Range");
        int slash = rest.indexOf('/');
        String kind = slash < 0 ? rest : rest.substring(0, slash);
        String tail = slash < 0 ? "" : rest.substring(slash + 1);
        switch (kind) {
            case "file": {
                String file = Uri.decode(tail);
                if (!MIME.containsKey(Dirs.extension(file))) return text(403, "Forbidden");
                return serveFile(new File(file), range);
            }
            case "art": {
                String[] parts = tail.split("/");
                String id = Uri.decode(parts[0]);
                if (!id.matches("[\\w-]+")) return text(400, "Bad request");
                boolean small = parts.length > 1 && "small".equals(parts[1]);
                File f = Dirs.artworkFile(context, id, small);
                if (!f.exists()) f = Dirs.artworkFile(context, id, false);
                return serveFile(f, range);
            }
            case "cover": {
                String name = new File(Uri.decode(tail)).getName();
                File custom = new File(Dirs.covers(context), name);
                if (custom.exists()) return serveFile(custom, range);
                try {
                    InputStream in = context.getAssets().open("public/covers/" + name);
                    Map<String, String> h = cors();
                    h.put("Cache-Control", "max-age=31536000");
                    return new WebResourceResponse("image/jpeg", null, 200, "OK", h, in);
                } catch (IOException e) {
                    return text(404, "Not found");
                }
            }
            case "remote": {
                String target = url.getQueryParameter("u");
                if (target == null || !target.matches("^https?://.*")) return text(400, "Bad request");
                return proxy(target, range);
            }
            default:
                return text(404, "Not found");
        }
    }

    private WebResourceResponse proxy(String target, String range) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(target).openConnection();
        c.setInstanceFollowRedirects(true);
        c.setConnectTimeout(20000);
        c.setReadTimeout(60000);
        c.setRequestProperty("User-Agent", EchoPlugin.USER_AGENT);
        if (range != null) c.setRequestProperty("Range", range);
        int status = c.getResponseCode();
        Map<String, String> h = cors();
        for (String name : new String[] { "Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Cache-Control" }) {
            String v = c.getHeaderField(name);
            if (v != null) h.put(name, v);
        }
        String type = c.getContentType() == null ? "application/octet-stream" : c.getContentType().split(";")[0].trim();
        InputStream body = status >= 400 ? c.getErrorStream() : c.getInputStream();
        String reason = c.getResponseMessage();
        return new WebResourceResponse(type, null, status, reason == null || reason.isEmpty() ? "OK" : reason, h, body);
    }

    private WebResourceResponse serveFile(File file, String range) throws IOException {
        if (!file.isFile()) return text(404, "Not found");
        String type = MIME.get(Dirs.extension(file.getName()));
        if (type == null) type = "application/octet-stream";
        long size = file.length();
        Map<String, String> h = cors();
        h.put("Accept-Ranges", "bytes");
        h.put("Cache-Control", type.startsWith("image") ? "max-age=31536000" : "no-cache");
        if (range != null) {
            java.util.regex.Matcher m = java.util.regex.Pattern.compile("bytes=(\\d*)-(\\d*)").matcher(range);
            if (m.find() && (!m.group(1).isEmpty() || !m.group(2).isEmpty())) {
                long start, end;
                if (m.group(1).isEmpty()) { start = Math.max(0, size - Long.parseLong(m.group(2))); end = size - 1; }
                else { start = Long.parseLong(m.group(1)); end = m.group(2).isEmpty() ? size - 1 : Long.parseLong(m.group(2)); }
                end = Math.min(end, size - 1);
                if (start > end) { start = 0; end = size - 1; }
                FileInputStream in = new FileInputStream(file);
                long skipped = 0;
                while (skipped < start) { long s = in.skip(start - skipped); if (s <= 0) break; skipped += s; }
                h.put("Content-Length", String.valueOf(end - start + 1));
                h.put("Content-Range", "bytes " + start + "-" + end + "/" + size);
                return new WebResourceResponse(type, null, 206, "Partial Content", h, new Limited(in, end - start + 1));
            }
        }
        h.put("Content-Length", String.valueOf(size));
        return new WebResourceResponse(type, null, 200, "OK", h, new FileInputStream(file));
    }

    private static String header(Map<String, String> headers, String name) {
        if (headers == null) return null;
        for (Map.Entry<String, String> e : headers.entrySet()) {
            if (e.getKey() != null && e.getKey().toLowerCase(Locale.ROOT).equals(name.toLowerCase(Locale.ROOT))) return e.getValue();
        }
        return null;
    }

    private static Map<String, String> cors() {
        Map<String, String> h = new HashMap<>();
        h.put("Access-Control-Allow-Origin", "*");
        h.put("Access-Control-Expose-Headers", "Content-Range, Content-Length, Accept-Ranges");
        return h;
    }

    private static WebResourceResponse text(int status, String message) {
        return new WebResourceResponse("text/plain", "utf-8", status, message, cors(), new java.io.ByteArrayInputStream(message.getBytes()));
    }

    /** Reads at most `remaining` bytes. */
    private static final class Limited extends FilterInputStream {
        private long remaining;
        Limited(InputStream in, long remaining) { super(in); this.remaining = remaining; }
        @Override public int read() throws IOException {
            if (remaining <= 0) return -1;
            int b = super.read();
            if (b >= 0) remaining--;
            return b;
        }
        @Override public int read(byte[] b, int off, int len) throws IOException {
            if (remaining <= 0) return -1;
            int n = super.read(b, off, (int) Math.min(len, remaining));
            if (n > 0) remaining -= n;
            return n;
        }
        @Override public int available() throws IOException { return (int) Math.min(super.available(), remaining); }
    }
}
