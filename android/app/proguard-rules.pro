# ONNX Runtime loads its native library and Java classes by reflection.
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**
