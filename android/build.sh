#!/bin/sh
# Builds XRCinema.apk with the Ubuntu packages aapt, apksigner, zipalign,
# dalvik-exchange and android-sdk-platform-23 (no Gradle or Android Studio).
set -e
cd "$(dirname "$0")"
JAR=${ANDROID_JAR:-/usr/lib/android-sdk/platforms/android-23/android.jar}
rm -rf out && mkdir -p out/classes
aapt2 compile --dir res -o out/res.zip
aapt2 link -o out/base.apk -I "$JAR" --manifest AndroidManifest.xml -A assets out/res.zip
javac -nowarn -encoding UTF-8 -source 8 -target 8 -bootclasspath "$JAR" -d out/classes src/app/xrcinema/*.java
dalvik-exchange --dex --min-sdk-version=26 --output=out/classes.dex out/classes
cp out/base.apk out/unsigned.apk
(cd out && zip -q unsigned.apk classes.dex)
zipalign -f -p 4 out/unsigned.apk out/aligned.apk
[ -f debug.keystore ] || keytool -genkeypair -keystore debug.keystore -storepass android -keypass android \
    -alias debug -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=XR Cinema debug" >/dev/null 2>&1
apksigner sign --ks debug.keystore --ks-pass pass:android --key-pass pass:android --out out/XRCinema.apk out/aligned.apk
apksigner verify out/XRCinema.apk && echo "built out/XRCinema.apk"
