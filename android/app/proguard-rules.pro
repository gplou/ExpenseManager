# App-specific R8 rules.
#
# Do NOT add blanket `-keep class <lib>.** { *; }` rules here. Every library we
# ship (Flutter embedding + plugins, Play Services/Ads/Auth/Billing, ML Kit,
# RevenueCat, Sentry, PostHog, SQLCipher, Gson, AndroidX, coroutines) bundles
# its own consumer rules, which R8 picks up automatically. Blanket keeps stop
# R8 from shrinking/optimizing/obfuscating those libraries: a single
# `-keep class com.google.android.gms.** { *; }` pinned ~13k classes and put
# the app at 18% DEX optimization in Play Console (threshold 25%, build 59).
# Check build/app/outputs/mapping/release/seeds.txt after touching this file.

# Readable stack traces in Sentry (retraced via mapping.txt).
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
-keepattributes *Annotation*,Signature,Exceptions,InnerClasses

# home_widget resolves the widget provider by class name from Dart.
-keep class es.antonborri.home_widget.** { *; }
-dontwarn es.antonborri.home_widget.**

# ML Kit (text recognition) instantiates its registrars by reflection through
# firebase-components' ComponentDiscovery. firebase-components ships
# `-keep class * implements ComponentRegistrar` with no member spec, and R8
# full mode doesn't keep the implicit no-arg constructor for that, so
# discovery fails with NoSuchMethodException: ...Registrar.<init> [].
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
}

# Classes referenced by libraries but absent at runtime.
-dontwarn com.google.android.play.core.**
-dontwarn com.google.android.play.**
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn kotlinx.coroutines.**

# Apache Tika (transitive dep) references desktop-only JAXP APIs not present on Android
-dontwarn javax.xml.stream.**

# google_mlkit_text_recognition references every script's recognizer options
# (Chinese/Devanagari/Japanese/Korean) from its generic initialize() call even
# though we only use TextRecognitionScript.latin and never add those optional
# ML Kit script dependencies — safe to suppress, they're never instantiated.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
