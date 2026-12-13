# Preserve Flutter engine and plugin reflection/JNI classes under R8.
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class com.h.opencamscan.** { *; }
-dontwarn com.google.android.play.core.**
