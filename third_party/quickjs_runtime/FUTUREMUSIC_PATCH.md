# Local quickjs_runtime patch

Based on pub.dev quickjs_runtime 0.4.9 (MIT). QuickJS 2024-01-13 retains its upstream MIT notice in the native/quickjs/*.c source headers.

The build hook omits `-lpthread` for Android: pthread functions are exported by bionic libc and the NDK has no separate libpthread. All other platforms retain upstream linker flags. The native bridge and Dart API are unchanged.
