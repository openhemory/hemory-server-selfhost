import 'dart:ffi';  
import 'dart:typed_data';  
import 'package:ffi/ffi.dart';  

final DynamicLibrary libopus = DynamicLibrary.open('libopus.so');  

// 声明 Opus 库函数  
final opus_decoder_create = libopus.lookupFunction<  
    Pointer<Void> Function(Int32, Int32, Pointer<Int32>),  
    Pointer<Void> Function(int, int, Pointer<Int32>)>('opus_decoder_create');  
final opus_decode = libopus.lookupFunction<  
    Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32, Pointer<Int16>, Int32, Int32),  
    int Function(Pointer<Void>, Pointer<Uint8>, int, Pointer<Int16>, int, int)>('opus_decode');  
final opus_decoder_destroy = libopus.lookupFunction<Void Function(Pointer<Void>),  
    void Function(Pointer<Void>)>('opus_decoder_destroy');  

class OpusDecoder {  
  final Pointer<Void> _decoder;  
  final int _channels;  

  OpusDecoder(int sampleRate, int channels)  
      : _channels = channels,  
        _decoder = _initializeDecoder(sampleRate, channels);  

  static Pointer<Void> _initializeDecoder(int sampleRate, int channels) {  
    final errorPtr = calloc<Int32>();  
    final decoder = opus_decoder_create(sampleRate, channels, errorPtr);  
    final error = errorPtr.value;  
    calloc.free(errorPtr);  
    if (error != 0) {  
      throw Exception('Opus decoder initialization failed with error code: $error');  
    }  
    return decoder;  
  }  

  Uint16List decode(Uint8List encodedData, int frameSize) {  
    final pcmPtr = calloc<Int16>(frameSize * _channels);  

    try {  
      final dataPtr = calloc<Uint8>(encodedData.length);  
      dataPtr.asTypedList(encodedData.length).setAll(0, encodedData);  

      final samplesDecoded = opus_decode(  
        _decoder,  
        dataPtr,  
        encodedData.length,  
        pcmPtr,  
        frameSize,  
        0,  
      );  

      calloc.free(dataPtr);  

      if (samplesDecoded < 0) {  
        throw Exception('Opus decode failed with error code: $samplesDecoded');  
      }  
      return Uint16List.fromList(pcmPtr.asTypedList(samplesDecoded * _channels));  
    } finally {  
      calloc.free(pcmPtr);  
    }  
  }  

  void dispose() {  
    if (_decoder != nullptr) {  
      opus_decoder_destroy(_decoder);  
    }  
  }  
}