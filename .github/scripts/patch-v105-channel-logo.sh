#!/usr/bin/env bash
set -euo pipefail

ORIGINAL="JIVARA_TV_fixed_v1.0.5.apk"
EXPECTED="3cf4901339a76915fff028ad6314bc65b51a694de1dd63d4bdfad3dd52bc395d"

echo "$EXPECTED  $ORIGINAL" | sha256sum -c -
unzip -t "$ORIGINAL"
apktool d -f "$ORIGINAL" -o decoded
test -f decoded/assets/index.html
test -f decoded/smali_classes3/com/jivara/tv/MainActivity.smali
test -f 'decoded/smali_classes3/com/jivara/tv/MainActivity$NativeBridge.smali'

cat > JivaraPlayerOverlay.java <<'JAVA'
package com.jivara.tv;

import android.app.Activity;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.view.Gravity;
import android.view.SurfaceView;
import android.view.TextureView;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Map;
import java.util.WeakHashMap;
import java.util.concurrent.ConcurrentHashMap;

public final class JivaraPlayerOverlay {
    private static final Map<Activity, State> STATES = new WeakHashMap<>();
    private static final Map<String, Bitmap> CACHE = new ConcurrentHashMap<>();

    private static final class State {
        final ViewGroup player;
        final ImageView mark;
        String url = "";
        double x = 92.0, y = 7.0, widthDp = 104.0;
        State(ViewGroup player, ImageView mark) {
            this.player = player;
            this.mark = mark;
        }
    }

    private JivaraPlayerOverlay() {}

    public static void attach(Activity activity, View playerView, Object exoPlayer) {
        try {
            int contentId = activity.getResources().getIdentifier(
                "exo_content_frame", "id", activity.getPackageName());
            View content = contentId == 0 ? null : playerView.findViewById(contentId);
            if (!(content instanceof ViewGroup)) return;
            ViewGroup contentGroup = (ViewGroup) content;
            SurfaceView surface = findSurface(contentGroup);
            if (surface == null) return;

            ViewGroup surfaceParent = (ViewGroup) surface.getParent();
            if (surfaceParent == null) return;
            int index = surfaceParent.indexOfChild(surface);
            TextureView texture = new TextureView(activity);
            FrameLayout.LayoutParams textureParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
            surfaceParent.addView(texture, Math.max(0, index), textureParams);

            try {
                Method setTexture = exoPlayer.getClass().getMethod(
                    "setVideoTextureView", TextureView.class);
                setTexture.invoke(exoPlayer, texture);
            } catch (Throwable failure) {
                surfaceParent.removeView(texture);
                return;
            }
            surfaceParent.removeView(surface);

            if (!(playerView instanceof ViewGroup)) return;
            ViewGroup playerGroup = (ViewGroup) playerView;
            ImageView mark = new ImageView(activity);
            mark.setScaleType(ImageView.ScaleType.FIT_CENTER);
            mark.setAdjustViewBounds(true);
            mark.setBackgroundColor(Color.TRANSPARENT);
            mark.setClickable(false);
            mark.setFocusable(false);
            mark.setVisibility(View.GONE);
            mark.setElevation(1000.0f);
            FrameLayout.LayoutParams markParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.TOP | Gravity.LEFT);
            playerGroup.addView(mark, markParams);
            mark.bringToFront();

            State state = new State(playerGroup, mark);
            synchronized (STATES) { STATES.put(activity, state); }
            playerGroup.addOnLayoutChangeListener(
                (v, l, t, r, b, ol, ot, oright, ob) -> position(activity, state));
        } catch (Throwable ignored) {
        }
    }

    private static SurfaceView findSurface(View view) {
        if (view instanceof SurfaceView) return (SurfaceView) view;
        if (view instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) view;
            for (int i = 0; i < group.getChildCount(); i++) {
                SurfaceView found = findSurface(group.getChildAt(i));
                if (found != null) return found;
            }
        }
        return null;
    }

    public static void showMark(Activity activity, String url, double x, double y, double widthDp) {
        if (activity == null || url == null ||
            !(url.startsWith("https://") || url.startsWith("http://"))) return;
        activity.runOnUiThread(() -> {
            State state;
            synchronized (STATES) { state = STATES.get(activity); }
            if (state == null) return;
            state.url = url;
            state.x = Math.max(0.0, Math.min(100.0, x));
            state.y = Math.max(0.0, Math.min(100.0, y));
            state.widthDp = Math.max(40.0, Math.min(220.0, widthDp));
            state.mark.setVisibility(View.INVISIBLE);
            Bitmap cached = CACHE.get(url);
            if (cached != null) {
                applyBitmap(activity, state, url, cached);
                return;
            }
            new Thread(() -> {
                Bitmap bitmap = null;
                HttpURLConnection connection = null;
                try {
                    connection = (HttpURLConnection) new URL(url).openConnection();
                    connection.setConnectTimeout(8000);
                    connection.setReadTimeout(10000);
                    connection.setInstanceFollowRedirects(true);
                    connection.setRequestProperty("User-Agent", "JIVARA-TV/1.0 Android");
                    try (InputStream input = connection.getInputStream()) {
                        bitmap = BitmapFactory.decodeStream(input);
                    }
                } catch (Throwable ignored) {
                } finally {
                    if (connection != null) connection.disconnect();
                }
                if (bitmap != null) {
                    CACHE.put(url, bitmap);
                    Bitmap result = bitmap;
                    activity.runOnUiThread(() -> applyBitmap(activity, state, url, result));
                } else {
                    activity.runOnUiThread(() -> {
                        if (url.equals(state.url)) state.mark.setVisibility(View.GONE);
                    });
                }
            }, "JIVARA-logo-loader").start();
        });
    }

    private static void applyBitmap(Activity activity, State state, String url, Bitmap bitmap) {
        if (!url.equals(state.url)) return;
        float density = activity.getResources().getDisplayMetrics().density;
        int maxWidth = Math.max(1, Math.round((float) state.widthDp * density));
        int maxHeight = Math.max(1, Math.round(state.player.getHeight() * 0.24f));
        state.mark.setMaxWidth(maxWidth);
        state.mark.setMaxHeight(maxHeight);
        state.mark.setImageBitmap(bitmap);
        state.mark.setVisibility(View.VISIBLE);
        state.mark.requestLayout();
        state.mark.post(() -> position(activity, state));
    }

    private static void position(Activity activity, State state) {
        if (state == null || state.mark.getVisibility() != View.VISIBLE) return;
        int w = state.player.getWidth();
        int h = state.player.getHeight();
        if (w <= 0 || h <= 0) return;
        float density = activity.getResources().getDisplayMetrics().density;
        state.mark.setMaxWidth(Math.max(1, Math.round((float) state.widthDp * density)));
        state.mark.setMaxHeight(Math.max(1, Math.round(h * 0.24f)));
        state.mark.post(() -> {
            float cx = (float) (state.x * w / 100.0);
            float cy = (float) (state.y * h / 100.0);
            state.mark.setTranslationX(cx - state.mark.getWidth() / 2.0f);
            state.mark.setTranslationY(cy - state.mark.getHeight() / 2.0f);
            state.mark.bringToFront();
        });
    }

    public static void hideMark(Activity activity) {
        if (activity == null) return;
        activity.runOnUiThread(() -> {
            State state;
            synchronized (STATES) { state = STATES.get(activity); }
            if (state != null) {
                state.url = "";
                state.mark.setImageDrawable(null);
                state.mark.setVisibility(View.GONE);
            }
        });
    }
}
JAVA

python3 - <<'PY'
from pathlib import Path
main = Path("decoded/smali_classes3/com/jivara/tv/MainActivity.smali")
text = main.read_text(encoding="utf-8")
anchor = "    invoke-virtual {p1, v2}, Landroidx/media3/ui/PlayerView;->setPlayer(Landroidx/media3/common/Player;)V"
inject = anchor + "\n\n    # Use TextureView so the native JIVARA logo can be drawn over the video.\n    invoke-static {p0, p1, v2}, Lcom/jivara/tv/JivaraPlayerOverlay;->attach(Landroid/app/Activity;Landroid/view/View;Ljava/lang/Object;)V"
if text.count(anchor) != 1:
    raise SystemExit("Could not uniquely locate PlayerView.setPlayer in MainActivity.smali")
main.write_text(text.replace(anchor, inject, 1), encoding="utf-8")

bridge = Path("decoded/smali_classes3/com/jivara/tv/MainActivity$NativeBridge.smali")
b = bridge.read_text(encoding="utf-8")
if "showChannelMark(Ljava/lang/String;DDD)V" in b:
    raise SystemExit("Native channel-mark bridge already exists; refusing duplicate injection")
b += """
.method public showChannelMark(Ljava/lang/String;DDD)V
    .locals 8
    .annotation runtime Landroid/webkit/JavascriptInterface;
    .end annotation
    iget-object v0, p0, Lcom/jivara/tv/MainActivity$NativeBridge;->this$0:Lcom/jivara/tv/MainActivity;
    move-object v1, p1
    move-wide v2, p2
    move-wide v4, p4
    move-wide v6, p6
    invoke-static/range {v0 .. v7}, Lcom/jivara/tv/JivaraPlayerOverlay;->showMark(Landroid/app/Activity;Ljava/lang/String;DDD)V
    return-void
.end method

.method public hideChannelMark()V
    .locals 1
    .annotation runtime Landroid/webkit/JavascriptInterface;
    .end annotation
    iget-object v0, p0, Lcom/jivara/tv/MainActivity$NativeBridge;->this$0:Lcom/jivara/tv/MainActivity;
    invoke-static {v0}, Lcom/jivara/tv/JivaraPlayerOverlay;->hideMark(Landroid/app/Activity;)V
    return-void
.end method
"""
bridge.write_text(b, encoding="utf-8")
PY

cp app_bundle.html decoded/assets/index.html
python3 - <<'PY'
from pathlib import Path
p = Path("decoded/assets/index.html")
s = p.read_text(encoding="utf-8")
old_hide = """    function hideJivaraChannelMark() {
        if (!jivaraChannelMark) return;
        jivaraChannelMark.classList.remove('is-visible');
        jivaraChannelMark.removeAttribute('src');
    }"""
new_hide = """    function hideJivaraChannelMark() {
        try { if (window.AndroidPlayer && typeof AndroidPlayer.hideChannelMark === 'function') AndroidPlayer.hideChannelMark(); } catch (_) {}
        if (!jivaraChannelMark) return;
        jivaraChannelMark.classList.remove('is-visible');
        jivaraChannelMark.removeAttribute('src');
    }"""
if s.count(old_hide) != 1:
    raise SystemExit("Could not uniquely locate hideJivaraChannelMark()")
s = s.replace(old_hide, new_hide, 1)
old_show = "        jivaraChannelMark.classList.add('is-visible');"
new_show = """        jivaraChannelMark.classList.add('is-visible');
        try {
            if (window.AndroidPlayer && typeof AndroidPlayer.showChannelMark === 'function')
                AndroidPlayer.showChannelMark(channel.hzMark, x, y, width);
        } catch (_) {}"""
if s.count(old_show) != 1:
    raise SystemExit("Could not uniquely locate showJivaraChannelMark() end")
s = s.replace(old_show, new_show, 1)
p.write_text(s, encoding="utf-8")
if "AndroidPlayer.showChannelMark(channel.hzMark, x, y, width)" not in s:
    raise SystemExit("Native mark bridge call missing after patch")
PY

mkdir -p java-classes dex-out
javac -source 8 -target 8 -classpath "$ANDROID_HOME/platforms/android-35/android.jar" -d java-classes JivaraPlayerOverlay.java
"$ANDROID_HOME/build-tools/36.0.0/d8" --lib "$ANDROID_HOME/platforms/android-35/android.jar" --min-api 23 --output dex-out java-classes/com/jivara/tv/*.class
test -s dex-out/classes.dex

python3 - <<'PY'
import xml.etree.ElementTree as ET
p = "decoded/AndroidManifest.xml"
tree = ET.parse(p)
root = tree.getroot()
root.set("package", "com.jivara.tv.logotest")
ns = "{http://schemas.android.com/apk/res/android}"
root.set(ns + "versionName", "1.0.5-logo-test")
app = root.find("application")
if app is not None:
    app.set(ns + "label", "JIVARA TV TEST")
tree.write(p, encoding="utf-8", xml_declaration=True)
PY

BT="$ANDROID_HOME/build-tools/36.0.0"
apktool b --use-aapt2 --aapt "$BT/aapt2" decoded -o unsigned-test.apk

python3 - <<'PY'
import zipfile
from pathlib import Path
apk = Path("unsigned-test.apk")
dex_files = sorted(Path("dex-out").glob("classes*.dex"))
if not dex_files:
    raise SystemExit("No helper dex generated")
with zipfile.ZipFile(apk, "a") as z:
    names = set(z.namelist())
    index = 2
    for dex in dex_files:
        while f"classes{index}.dex" in names:
            index += 1
        name = f"classes{index}.dex"
        z.write(dex, name)
        names.add(name)
        index += 1
PY

"$BT/zipalign" -f -v 4 unsigned-test.apk aligned-test.apk
PASS="$(openssl rand -hex 24)"
keytool -genkeypair -v -keystore signing.jks -storepass "$PASS" -keypass "$PASS" -alias jivara -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=JIVARA TV Logo Test, OU=Android, O=JIVARA, L=Sulaymaniyah, C=IQ"
"$BT/apksigner" sign --ks signing.jks --ks-key-alias jivara --ks-pass "pass:$PASS" --key-pass "pass:$PASS" --out JIVARA_TV_v1.0.5_logo_overlay_TEST.apk aligned-test.apk
"$BT/apksigner" verify --verbose JIVARA_TV_v1.0.5_logo_overlay_TEST.apk
"$BT/zipalign" -c -v 4 JIVARA_TV_v1.0.5_logo_overlay_TEST.apk
"$BT/aapt" dump badging JIVARA_TV_v1.0.5_logo_overlay_TEST.apk | grep -E "package: name='com.jivara.tv.logotest'|application-label:'JIVARA TV TEST'"
unzip -l JIVARA_TV_v1.0.5_logo_overlay_TEST.apk | grep -E 'classes[0-9]*\.dex|assets/index.html'
test -s JIVARA_TV_v1.0.5_logo_overlay_TEST.apk
sha256sum JIVARA_TV_v1.0.5_logo_overlay_TEST.apk
