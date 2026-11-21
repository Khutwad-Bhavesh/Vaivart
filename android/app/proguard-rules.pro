-keep class com.vaivart.app.** { *; }
-keepclassmembers class com.vaivart.app.** { *; }

# Media3 Transformer / ExoPlayer / Effect
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# Flutter & plugins
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-dontwarn io.flutter.**
