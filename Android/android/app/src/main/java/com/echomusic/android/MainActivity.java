package com.echomusic.android;

import android.content.pm.PackageManager;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import android.view.ViewGroup;
import android.webkit.WebSettings;
import android.webkit.WebView;
import androidx.activity.OnBackPressedCallback;
import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.core.view.WindowInsetsControllerCompat;
import com.getcapacitor.BridgeActivity;
import com.getcapacitor.JSObject;
import java.util.Locale;

public class MainActivity extends BridgeActivity {
    /** System bar insets in CSS pixels: top, bottom, left, right. */
    private final int[] insets = { 0, 0, 0, 0 };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        registerPlugin(EchoPlugin.class);
        super.onCreate(savedInstanceState);
        if (bridge == null) return;

        // Edge to edge, like iOS: Echo draws behind the status and navigation bars.
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        getWindow().setStatusBarColor(Color.TRANSPARENT);
        getWindow().setNavigationBarColor(Color.TRANSPARENT);
        if (Build.VERSION.SDK_INT >= 29) getWindow().setNavigationBarContrastEnforced(false);
        setLightBars(false);

        bridge.setWebViewClient(new MediaServer(bridge));
        WebView web = bridge.getWebView();
        WebSettings settings = web.getSettings();
        settings.setMediaPlaybackRequiresUserGesture(false);
        settings.setTextZoom(100);
        web.setOverScrollMode(WebView.OVER_SCROLL_NEVER);
        web.setBackgroundColor(Color.parseColor("#1c1f24"));

        ViewCompat.setOnApplyWindowInsetsListener(web, (view, windowInsets) -> {
            float density = getResources().getDisplayMetrics().density;
            Insets bars = windowInsets.getInsets(WindowInsetsCompat.Type.systemBars() | WindowInsetsCompat.Type.displayCutout());
            Insets ime = windowInsets.getInsets(WindowInsetsCompat.Type.ime());
            insets[0] = Math.round(bars.top / density);
            insets[1] = Math.round(bars.bottom / density);
            insets[2] = Math.round(bars.left / density);
            insets[3] = Math.round(bars.right / density);
            // The keyboard shrinks the web view, so fields stay visible above it.
            ViewGroup.MarginLayoutParams lp = (ViewGroup.MarginLayoutParams) view.getLayoutParams();
            int bottom = Math.max(0, ime.bottom);
            if (lp.bottomMargin != bottom) { lp.bottomMargin = bottom; view.setLayoutParams(lp); }
            boolean keyboard = ime.bottom > 0;
            web.post(() -> web.evaluateJavascript(String.format(Locale.ROOT,
                "window.__echoInsets && window.__echoInsets(%d,%d,%d,%d,%b)", insets[0], keyboard ? 0 : insets[1], insets[2], insets[3], keyboard), null));
            return WindowInsetsCompat.CONSUMED;
        });

        // Back goes back inside Echo (Now Playing, sheets, pages); the interface decides.
        getOnBackPressedDispatcher().addCallback(this, new OnBackPressedCallback(true) {
            @Override
            public void handleOnBackPressed() {
                EchoPlugin.emit("backButton", new JSObject());
            }
        });

        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(this, "android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
            ActivityCompat.requestPermissions(this, new String[] { "android.permission.POST_NOTIFICATIONS" }, 7);
        }
    }

    int[] insets() { return insets.clone(); }

    /** Dark icons on light backgrounds, light icons on dark ones. */
    void setLightBars(boolean lightBackground) {
        WindowInsetsControllerCompat c = WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        c.setAppearanceLightStatusBars(lightBackground);
        c.setAppearanceLightNavigationBars(lightBackground);
    }

    @Override
    public void onDestroy() {
        PlaybackService.stop(this);
        super.onDestroy();
    }
}
