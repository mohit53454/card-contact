# ML Kit finds and loads its components by reflection. Without these rules the
# release build (R8 code shrinking) removes the no-argument constructors and the
# app crashes as soon as scanning starts.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
    *;
}
-keep class com.google.mlkit.** { *; }
-keep class com.google.firebase.components.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.firebase.**
# ONNX Runtime loads its native library and Java classes by reflection.
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**
