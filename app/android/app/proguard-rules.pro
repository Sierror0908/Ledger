# JNI resolves Kotlin configuration properties and result constructors by name.
-keep class com.k2fsa.sherpa.onnx.** { *; }
# ONNX Runtime resolves its Java bindings through JNI.
-keep class ai.onnxruntime.** { *; }
