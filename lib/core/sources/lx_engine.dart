import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:quickjs_runtime/quickjs_runtime.dart';

import '../models/music.dart';

const _asset = 'package:quickjs_runtime/src/quickjs_ffi.dart';
@Native<Void Function(Pointer<Void>, Size)>(
  symbol: 'JS_SetMemoryLimit',
  assetId: _asset,
)
external void _memoryLimit(Pointer<Void> runtime, int limit);
@Native<Void Function(Pointer<Void>, Size)>(
  symbol: 'JS_SetMaxStackSize',
  assetId: _asset,
)
external void _stackLimit(Pointer<Void> runtime, int limit);
typedef _Interrupt = Int32 Function(Pointer<Void>, Pointer<Void>);
@Native<
  Void Function(
    Pointer<Void>,
    Pointer<NativeFunction<_Interrupt>>,
    Pointer<Void>,
  )
>(symbol: 'JS_SetInterruptHandler', assetId: _asset)
external void _interruptHandler(
  Pointer<Void> runtime,
  Pointer<NativeFunction<_Interrupt>> callback,
  Pointer<Void> opaque,
);

/// Owned by one worker isolate, with a finite memory and per-evaluation CPU budget.
class LxEngine {
  LxEngine() {
    runtime = ffi.createRuntime();
    _memoryLimit(runtime, 32 * 1024 * 1024);
    _stackLimit(runtime, 512 * 1024);
    _interrupt = NativeCallable<_Interrupt>.isolateLocal(
      (Pointer<Void> runtime, Pointer<Void> opaque) =>
          DateTime.now().microsecondsSinceEpoch > deadline ? 1 : 0,
      exceptionalReturn: 1,
    );
    _interruptHandler(runtime, _interrupt.nativeFunction, nullptr);
    context = ffi.createContext(runtime);
  }
  final ffi = QuickjsFfi();
  late final Pointer<Void> runtime, context;
  late final NativeCallable<_Interrupt> _interrupt;
  final callbacks = <NativeCallable>[];
  int deadline = 0;

  void register(String name, Object? Function(List<dynamic>) callback) {
    final native =
        NativeCallable<Pointer<Utf8> Function(Pointer<Utf8>)>.isolateLocal((
          Pointer<Utf8> pointer,
        ) {
          try {
            final decoded = jsonDecode(pointer.toDartString());
            return jsonEncode(callback(decoded is List ? decoded : [decoded]))
                .toNativeUtf8();
          } catch (_) {
            return nullptr;
          }
        });
    callbacks.add(native);
    ffi.registerHostFn(context, name, native.nativeFunction);
  }

  void evaluate(String code) {
    deadline = DateTime.now().microsecondsSinceEpoch + 1000000;
    final errors = <String?>[];
    ffi.eval(context, code, 'source.js', errors);
    if (errors.isNotEmpty && errors.first != null) {
      throw const MusicFailure('音源脚本执行失败或超时');
    }
    if (ffi.executePendingJobsCapped(context, 1000) < 0) {
      throw const MusicFailure('音源脚本执行失败');
    }
  }

  void dispose() {
    ffi.destroy(runtime, context);
    for (final callback in callbacks) {
      callback.close();
    }
    _interrupt.close();
  }
}
