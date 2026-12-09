package com.echomusic.android;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Echo Share on Android (see Documentation/EchoShare.md): while the share screen is open,
 * the song files are served on the local network and announced with their 6-digit code,
 * so another Echo (iPhone or Android) on the same Wi-Fi takes them over directly.
 */
final class EchoShare {
    static final String SERVICE_TYPE = "_echoshare._tcp";

    /** A song file offered for direct transfer; `artwork` is the song id of its cover. */
    static final class Entry {
        final File file;
        final String ext;
        final String artwork;
        Entry(File file, String ext, String artwork) { this.file = file; this.ext = ext; this.artwork = artwork; }
    }

    interface SentListener { void sent(int count); }

    private static ServerSocket server;
    private static ExecutorService pool;
    private static NsdManager.RegistrationListener registration;
    private static int sent;

    private EchoShare() {}

    // MARK: Serving

    static synchronized Map<String, Object> start(Context context, String list, List<Entry> entries, String code, SentListener listener) throws IOException {
        stop(context);
        String token = randomToken();
        byte[] listData = list.getBytes(StandardCharsets.UTF_8);
        ServerSocket socket = new ServerSocket(0);
        server = socket;
        pool = Executors.newCachedThreadPool();
        sent = 0;
        ExecutorService executor = pool;
        Thread accept = new Thread(() -> {
            while (!socket.isClosed()) {
                try {
                    Socket client = socket.accept();
                    executor.execute(() -> serve(context, client, token, listData, entries, listener));
                } catch (IOException e) {
                    if (socket.isClosed()) return;
                }
            }
        }, "echo-share");
        accept.setDaemon(true);
        accept.start();

        List<String> addresses = localAddresses();
        int port = socket.getLocalPort();
        advertise(context, code, String.join(",", addresses), port, token);
        Map<String, Object> host = new java.util.HashMap<>();
        host.put("addresses", addresses);
        host.put("port", port);
        host.put("token", token);
        return host;
    }

    static synchronized void stop(Context context) {
        if (registration != null) {
            try { nsd(context).unregisterService(registration); } catch (Exception ignored) { }
            registration = null;
        }
        if (server != null) {
            try { server.close(); } catch (IOException ignored) { }
            server = null;
        }
        if (pool != null) { pool.shutdown(); pool = null; }
    }

    private static NsdManager nsd(Context context) {
        return (NsdManager) context.getApplicationContext().getSystemService(Context.NSD_SERVICE);
    }

    private static void advertise(Context context, String code, String addresses, int port, String token) {
        try {
            NsdServiceInfo info = new NsdServiceInfo();
            info.setServiceName("Echo " + code);
            info.setServiceType(SERVICE_TYPE);
            info.setPort(port);
            info.setAttribute("code", code);
            info.setAttribute("a", addresses);
            info.setAttribute("p", String.valueOf(port));
            info.setAttribute("k", token);
            NsdManager.RegistrationListener listener = new NsdManager.RegistrationListener() {
                @Override public void onRegistrationFailed(NsdServiceInfo s, int error) { EchoPlugin.log(context, "share: announce failed " + error); }
                @Override public void onUnregistrationFailed(NsdServiceInfo s, int error) { }
                @Override public void onServiceRegistered(NsdServiceInfo s) { }
                @Override public void onServiceUnregistered(NsdServiceInfo s) { }
            };
            registration = listener;
            nsd(context).registerService(info, NsdManager.PROTOCOL_DNS_SD, listener);
        } catch (Exception e) {
            // The QR code and the link carry the address too: the code is a convenience.
            EchoPlugin.log(context, "share: announce failed " + e);
        }
    }

    private static void serve(Context context, Socket client, String token, byte[] list, List<Entry> entries, SentListener listener) {
        try (Socket socket = client) {
            socket.setSoTimeout(30000);
            InputStream in = new BufferedInputStream(socket.getInputStream());
            String line = readLine(in);
            // The rest of the request head is not needed.
            String header;
            do { header = readLine(in); } while (header != null && !header.isEmpty());
            OutputStream out = socket.getOutputStream();
            String[] fields = line == null ? new String[0] : line.split(" ");
            if (fields.length < 2) return;
            String target = fields[1];
            int query = target.indexOf('?');
            if (query >= 0) target = target.substring(0, query);
            List<String> parts = new ArrayList<>();
            for (String p : target.split("/")) if (!p.isEmpty()) parts.add(p);
            if (parts.size() < 2 || !parts.get(0).equals(token)) { respond(out, "404 Not Found", "text/plain", "Not found".getBytes(StandardCharsets.UTF_8), ""); return; }
            switch (parts.get(1)) {
                case "list":
                    respond(out, "200 OK", "application/json", list, "");
                    return;
                case "song": {
                    Entry entry = entry(entries, parts);
                    if (entry == null || !entry.file.isFile()) { respond(out, "404 Not Found", "text/plain", "Not found".getBytes(StandardCharsets.UTF_8), ""); return; }
                    long size = entry.file.length();
                    out.write(head("200 OK", mime(entry.ext), size, "X-Echo-Extension: " + entry.ext + "\r\n"));
                    try (FileInputStream file = new FileInputStream(entry.file)) {
                        byte[] buffer = new byte[256 * 1024];
                        int n;
                        while ((n = file.read(buffer)) > 0) out.write(buffer, 0, n);
                    }
                    out.flush();
                    synchronized (EchoShare.class) { sent++; if (listener != null) listener.sent(sent); }
                    return;
                }
                case "cover": {
                    Entry entry = entry(entries, parts);
                    File art = entry == null || entry.artwork == null ? null : Dirs.artworkFile(context, entry.artwork, false);
                    if (art == null || !art.isFile()) { respond(out, "404 Not Found", "text/plain", "Not found".getBytes(StandardCharsets.UTF_8), ""); return; }
                    respond(out, "200 OK", "image/jpeg", readAll(new FileInputStream(art)), "");
                    return;
                }
                default:
                    respond(out, "404 Not Found", "text/plain", "Not found".getBytes(StandardCharsets.UTF_8), "");
            }
        } catch (IOException ignored) {
            // The other phone went away.
        }
    }

    private static Entry entry(List<Entry> entries, List<String> parts) {
        if (parts.size() != 3) return null;
        try {
            int index = Integer.parseInt(parts.get(2));
            return index >= 0 && index < entries.size() ? entries.get(index) : null;
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private static String readLine(InputStream in) throws IOException {
        ByteArrayOutputStream line = new ByteArrayOutputStream();
        int c;
        while ((c = in.read()) >= 0) {
            if (c == '\n') break;
            if (c != '\r') line.write(c);
            if (line.size() > 8192) throw new IOException("Request too long");
        }
        if (c < 0 && line.size() == 0) return null;
        return line.toString("UTF-8");
    }

    private static byte[] head(String status, String type, long length, String extra) {
        return ("HTTP/1.1 " + status + "\r\nContent-Type: " + type + "\r\nContent-Length: " + length
            + "\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Expose-Headers: X-Echo-Extension\r\n"
            + extra + "Connection: close\r\n\r\n").getBytes(StandardCharsets.UTF_8);
    }

    private static void respond(OutputStream out, String status, String type, byte[] body, String extra) throws IOException {
        out.write(head(status, type, body.length, extra));
        out.write(body);
        out.flush();
    }

    static String mime(String ext) {
        switch (ext) {
            case "mp3": return "audio/mpeg";
            case "m4a": case "mp4": case "alac": return "audio/mp4";
            case "aac": return "audio/aac";
            case "flac": return "audio/flac";
            case "wav": return "audio/wav";
            case "ogg": case "opus": return "audio/ogg";
            case "webm": return "audio/webm";
            default: return "application/octet-stream";
        }
    }

    private static String randomToken() {
        byte[] bytes = new byte[12];
        new SecureRandom().nextBytes(bytes);
        StringBuilder s = new StringBuilder();
        for (byte b : bytes) s.append(String.format(Locale.ROOT, "%02x", b));
        return s.toString();
    }

    /** The phone's IPv4 addresses on Wi-Fi, a hotspot or USB tethering; Wi-Fi first. */
    static List<String> localAddresses() {
        List<String> preferred = new ArrayList<>();
        List<String> other = new ArrayList<>();
        try {
            for (NetworkInterface nif : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!nif.isUp() || nif.isLoopback()) continue;
                String name = nif.getName().toLowerCase(Locale.ROOT);
                if (name.startsWith("rmnet") || name.startsWith("ccmni") || name.startsWith("dummy") || name.startsWith("tun")) continue;
                for (InetAddress address : Collections.list(nif.getInetAddresses())) {
                    if (!(address instanceof Inet4Address) || address.isLoopbackAddress() || address.isLinkLocalAddress()) continue;
                    String a = address.getHostAddress();
                    if (name.startsWith("wlan") || name.startsWith("ap") || name.startsWith("swlan") || name.startsWith("eth")) preferred.add(a); else other.add(a);
                }
            }
        } catch (Exception ignored) { }
        preferred.addAll(other);
        return preferred;
    }

    // MARK: Finding a code

    /** The host sharing `code` on this network, or null after `timeout` ms. */
    static Map<String, Object> find(Context context, String code, long timeout) throws InterruptedException {
        NsdManager manager = nsd(context);
        AtomicReference<Map<String, Object>> found = new AtomicReference<>();
        AtomicBoolean done = new AtomicBoolean(false);
        Object signal = new Object();
        List<NsdServiceInfo> pending = Collections.synchronizedList(new ArrayList<>());
        AtomicBoolean resolving = new AtomicBoolean(false);
        WifiManager wifi = (WifiManager) context.getApplicationContext().getSystemService(Context.WIFI_SERVICE);
        WifiManager.MulticastLock multicast = wifi != null ? wifi.createMulticastLock("echo-share") : null;
        if (multicast != null) { multicast.setReferenceCounted(false); multicast.acquire(); }

        Runnable[] next = new Runnable[1];
        next[0] = () -> {
            if (done.get() || pending.isEmpty() || !resolving.compareAndSet(false, true)) return;
            NsdServiceInfo service = pending.remove(0);
            try {
                manager.resolveService(service, new NsdManager.ResolveListener() {
                    @Override public void onResolveFailed(NsdServiceInfo s, int error) { resolving.set(false); next[0].run(); }
                    @Override public void onServiceResolved(NsdServiceInfo s) {
                        Map<String, byte[]> txt = s.getAttributes();
                        String c = text(txt.get("code"));
                        if (code.equals(c)) {
                            List<String> addresses = new ArrayList<>();
                            for (String a : text(txt.get("a")).split(",")) if (!a.isEmpty()) addresses.add(a);
                            if (s.getHost() != null && s.getHost() instanceof Inet4Address && !addresses.contains(s.getHost().getHostAddress())) addresses.add(0, s.getHost().getHostAddress());
                            Map<String, Object> host = new java.util.HashMap<>();
                            host.put("addresses", addresses);
                            int port = s.getPort();
                            try { port = Integer.parseInt(text(txt.get("p"))); } catch (NumberFormatException ignored) { }
                            host.put("port", port);
                            host.put("token", text(txt.get("k")));
                            if (!addresses.isEmpty() && !text(txt.get("k")).isEmpty()) {
                                found.set(host);
                                done.set(true);
                                synchronized (signal) { signal.notifyAll(); }
                            }
                        }
                        resolving.set(false);
                        next[0].run();
                    }
                });
            } catch (Exception e) {
                resolving.set(false);
            }
        };

        NsdManager.DiscoveryListener discovery = new NsdManager.DiscoveryListener() {
            @Override public void onStartDiscoveryFailed(String type, int error) { done.set(true); synchronized (signal) { signal.notifyAll(); } }
            @Override public void onStopDiscoveryFailed(String type, int error) { }
            @Override public void onDiscoveryStarted(String type) { }
            @Override public void onDiscoveryStopped(String type) { }
            @Override public void onServiceFound(NsdServiceInfo service) {
                // "Echo 123456" names the code; other services are resolved only when the name says nothing.
                String name = service.getServiceName();
                if (name != null && name.startsWith("Echo ") && !name.endsWith(code)) return;
                pending.add(name != null && name.endsWith(code) ? 0 : pending.size(), service);
                next[0].run();
            }
            @Override public void onServiceLost(NsdServiceInfo service) { }
        };
        try {
            manager.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, discovery);
            long until = System.currentTimeMillis() + timeout;
            synchronized (signal) {
                while (!done.get()) {
                    long left = until - System.currentTimeMillis();
                    if (left <= 0) break;
                    signal.wait(Math.min(left, 500));
                }
            }
        } finally {
            done.set(true);
            try { manager.stopServiceDiscovery(discovery); } catch (Exception ignored) { }
            if (multicast != null) multicast.release();
        }
        return found.get();
    }

    private static String text(byte[] value) {
        return value == null ? "" : new String(value, StandardCharsets.UTF_8);
    }

    // MARK: Receiving

    /** Downloads a song from another Echo into `dir` as "base.<ext>". Returns the file. */
    static File receive(String url, File dir, String base, ProgressListener progress) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(6000);
        c.setReadTimeout(60000);
        int status = c.getResponseCode();
        if (status >= 400) throw new IOException("HTTP " + status);
        String ext = c.getHeaderField("X-Echo-Extension");
        if (ext == null || !ext.matches("[a-z0-9]{1,5}")) ext = "mp3";
        File target = Dirs.unique(dir, base, "." + ext);
        File temp = new File(target.getPath() + ".part");
        long total = c.getContentLengthLong();
        long got = 0, last = 0;
        try (InputStream in = c.getInputStream(); FileOutputStream out = new FileOutputStream(temp)) {
            byte[] buffer = new byte[128 * 1024];
            int n;
            while ((n = in.read(buffer)) > 0) {
                out.write(buffer, 0, n);
                got += n;
                long now = System.currentTimeMillis();
                if (progress != null && total > 0 && now - last > 200) { last = now; progress.progress((double) got / total); }
            }
        } catch (IOException e) {
            temp.delete();
            throw e;
        }
        if (total > 0 && got < total) { temp.delete(); throw new IOException("Transfer interrupted"); }
        if (!temp.renameTo(target)) { temp.delete(); throw new IOException("Could not save the song"); }
        return target;
    }

    interface ProgressListener { void progress(double fraction); }

    static byte[] readAll(InputStream in) throws IOException {
        try (InputStream input = in) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[64 * 1024];
            int n;
            while ((n = input.read(buffer)) > 0) out.write(buffer, 0, n);
            return out.toByteArray();
        }
    }
}
