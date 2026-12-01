# ML Kit (lyrics translation) reads some of its classes by reflection;
# shrinking them made language identification crash in release builds.
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }

# jaudiotagger (writing tags) picks tag classes by reflection and mentions
# desktop-only image classes it never uses on Android.
-keep class org.jaudiotagger.** { *; }
-dontwarn java.awt.**
-dontwarn javax.imageio.**
-dontwarn javax.swing.**
