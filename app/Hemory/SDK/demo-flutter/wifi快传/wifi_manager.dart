import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:wifi_iot/wifi_iot.dart';
import 'package:flutter/services.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'dart:convert'; // 包含utf8编解码器
import 'globals.dart';
//import 'BluetoothManager.dart';
//import 'SendCommandResult.dart';


class WiFiManager {
  // region Singleton Implementation
  static final WiFiManager _instance = WiFiManager._internal();
  factory WiFiManager() => _instance;
  WiFiManager._internal() {
    _init();
  }
 
  static const String _serverIP = '192.168.43.1';
  static const int _port = 3005;
  static const Duration _connectionTimeout = Duration(seconds: 5);
  static const int _maxRetryAttempts = 3;
  
  static const int _commandPort = 3006; // 命令端口
  Socket? _commandSocket;
  bool _isCommandConnected = false;
  final StreamController<List<int>> _commandController = StreamController.broadcast();
  // 获取命令流
  Stream<List<int>> get commandStream => _commandController.stream;
  
  final MethodChannel _channel = const MethodChannel('com.example.wifi/connect');
  final StreamController<List<int>> _responseController = StreamController.broadcast();
  
  Socket? _socket;
  bool _isConnected = false;
  bool _isConnecting = false;
  // endregion

  bool get isConnected => _isConnected;
  Stream<List<int>> get dataStream => _responseController.stream;

  void _init() {
    _responseController.onCancel = _handleStreamCancel;
  }

  // region Core Functionality
  Future<bool> connect() async {
    if (_isConnecting) return false;
    _isConnecting = true;

    try {
      //if (!await _validatePermissions()) return false;
      if (!await checkPermissions()) return false;
      if (!await connectToWiFiNetwork()) return false;
      await Future.delayed(const Duration(milliseconds: 100));
      // 同时建立数据通道和命令通道
      if (!await _establishSocketConnection()) return false;
      await Future.delayed(const Duration(milliseconds: 200));
      if (!await connectCommandChannel()) return false;

      _isConnected = true;
      return true;
    } on SocketException catch (e) {
      _logError('Socket connection error', e);
      return false;
    } on PlatformException catch (e) {
      _logError('Platform operation failed', e);
      return false;
    } catch (e) {
      _logError('Connection failed, unexpected error', e);
      return false;
    } finally {
      _isConnecting = false;
    }
  }

  Future<void> sendData(List<int> data) async {
    if (!_validateConnection()) return;

    try {
      _socket!.add(data);
      await _socket!.flush();
      debugPrint("Data sent successfully: ${data.length} bytes");
    } on SocketException catch (e) {
      _handleSocketError(e);
      rethrow;
    }
  }

  Future<void> disconnect() async {
    await _socket?.close();
    await _commandSocket?.close();
    _socket = null;
    _commandSocket = null;
    _isConnected = false;
    _isCommandConnected = false;
    debugPrint("All connections disconnected");
  }
  // endregion

  // region Connection Management
  Future<void> reconnect() async {
    for (int attempt = 1; attempt <= _maxRetryAttempts; attempt++) {
      debugPrint("Reconnection attempt $attempt/$_maxRetryAttempts");
      if (await connect()) return;
      await Future.delayed(_connectionTimeout);
    }
    throw ConnectionException('Maximum reconnection attempts exceeded');
  }
  
  // 检查权限
  Future<bool> checkPermissions() async {
    try {
      return await _channel.invokeMethod('checkPermissions');
    } catch (e) {
      return false;
    }
  }
  
  // 打开WiFi设置
  void openWifiSettings() {
    _channel.invokeMethod('openWifiSettings');
  }

  // 检查WiFi状态的方法
  Future<bool> checkWifiEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isWifiEnabled') ?? false;
    } on PlatformException catch (e) {
      print("检查WiFi状态失败: ${e.message}");
      return false;
    }
  }

  bool _validateConnection() {
    if (_isConnected && _socket != null) return true;
    debugPrint("No active connection");
    return false;
  }
  // endregion

  // region WiFi Operations
  Future<bool> connectToWiFiNetwork() async {
    try {
      if (await _isAlreadyConnected()) return true;
      
      // 通过平台通道调用kotlin原生代码
      final result = await _channel.invokeMethod<bool>(
        'connectToWifi', 
        {
        'ssid': globalWifiSsid,  //'test_8711'
        'password': 'y9h17Gku'
        }
      );
      return result ?? false;
    } on PlatformException catch (e) {
      _logError('WiFi connection failed', e);
      return false;
    }
  }

  Future<bool> _isAlreadyConnected() async {
    try {
      final currentSSID = await WiFiForIoTPlugin.getSSID();
      return currentSSID?.replaceAll('"', '') == globalWifiSsid;
    } on PlatformException catch (e) {
      _logError('SSID retrieval failed', e);
      return false;
    }
  }

  // region Socket Operations
  Future<bool> _establishSocketConnection() async {
    try {
      _socket = await Socket.connect(_serverIP, _port)
        ..setOption(SocketOption.tcpNoDelay, true)
        ..listen(
          _handleIncomingData,
          onError: _handleSocketError,
          onDone: _handleSocketDisconnect,
        );

      debugPrint("Data channel connected on port 3005");
      return true;
    } on SocketException catch (e) {
      _logError('Data channel connection failed', e);
      return false;
    }
  }

  void _handleIncomingData(List<int> data) {
    if (data.isNotEmpty) {
      _responseController.add(data);
      //debugPrint("Received ${data.length} bytes");
    }
  }

  void _handleSocketError(Object error) {
    _logError('Socket error occurred', error);
    _isConnected = false;
  }

  void _handleSocketDisconnect() {
    debugPrint("Socket connection closed");
    _isConnected = false;
  }
  
  // 命令通道连接方法
  Future<bool> connectCommandChannel() async {
    if (_isCommandConnected) return true;
    
    try {
      _commandSocket = await Socket.connect(_serverIP, _commandPort, timeout: _connectionTimeout)
        ..setOption(SocketOption.tcpNoDelay, true)
        ..listen(
          _handleCommandData,
          onError: _handleCommandError,
          onDone: _handleCommandDisconnect,
        );

      _isCommandConnected = true;
      debugPrint("Command channel connected on port $_commandPort");
      return true;
    } on SocketException catch (e) {
      _logError('Command channel connection failed', e);
      return false;
    }
  }
  
  
  // 将十六进制ASCII转换回原始字节
  List<int> _convertFromHexAscii(List<int> hexAsciiData) {
    try {
      String asciiString = utf8.decode(hexAsciiData);
      // 移除空格和换行符
      asciiString = asciiString.replaceAll(RegExp(r'[ \r\n]'), '');
      
      // 检查是否是有效的十六进制ASCII字符串
      if (asciiString.length % 2 != 0) {
        debugPrint("无效的十六进制ASCII字符串长度");
        return [];
      }
      
      List<int> result = [];
      for (int i = 0; i < asciiString.length; i += 2) {
        String hexPair = asciiString.substring(i, i + 2);
        try {
          int byteValue = int.parse(hexPair, radix: 16);
          result.add(byteValue);
        } catch (e) {
          debugPrint("解析十六进制 '$hexPair' 时出错: $e");
          return [];
        }
      }
      
      return result;
    } catch (e) {
      debugPrint("转换十六进制ASCII时出错: $e");
      return [];
    }
  }
  
  
  // 新增方法：将十六进制ASCII转换为原始字节
  List<int> _convertHexAsciiToBytes(List<int> hexAsciiData) {
    try {
      String hexString = utf8.decode(hexAsciiData);
      
      // 移除空格和换行符
      hexString = hexString.replaceAll(RegExp(r'[ \r\n]'), '');
      
      // 检查字符串长度是否为偶数
      if (hexString.length % 2 != 0) {
        debugPrint("十六进制字符串长度不是偶数，无法正确转换");
        return [];
      }
      
      List<int> result = [];
      
      // 每两个字符一组进行转换
      for (int i = 0; i < hexString.length; i += 2) {
        String hexPair = hexString.substring(i, i + 2);
        
        try {
          // 将十六进制字符串转换为字节
          int byteValue = int.parse(hexPair, radix: 16);
          result.add(byteValue);
        } catch (e) {
          debugPrint("解析十六进制 '$hexPair' 时出错: $e");
          return [];
        }
      }
      
      return result;
    } catch (e) {
      debugPrint("转换十六进制ASCII时出错: $e");
      return [];
    }
  }
    
  // 处理WiFi模式下的文件上传相关命令
  void _handleWiFiFileUploadCommands(List<int> data) {
    try {
      // 将十六进制ASCII数据转换回原始字节命令
      List<int> originalCommand = _convertHexAsciiToBytes(data);
      
      if (originalCommand.isNotEmpty) {
        // 调用蓝牙管理器中的文件上传处理方法
        // 这里需要确保BluetoothManager实例可以访问到uploadFileDealwith方法
        // 由于存在循环依赖问题，我们通过Stream来传递数据
        debugPrint("转换后的原始命令: ${originalCommand.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");
        
        // 只在这里发送一次转换后的数据
        _commandController.add(originalCommand);
      }else {
        // 如果转换失败，发送原始数据（作为备用）
        _commandController.add(data);
      }
    } catch (e) {
      debugPrint("处理WiFi文件上传命令时出错: $e");
      // 出错时发送原始数据
      _commandController.add(data);
    }
  }
  
  // 处理命令数据
  void _handleCommandData(List<int> data) {
    if (data.isNotEmpty) {
      _commandController.add(data);
      
      // 特别处理文件传输完成指令 (0x04 0x02)
      //if (data.length >= 2 && data[0] == 0x04 && data[1] == 0x02) {
      //if (data.length >= 2 && data[0] == 0x34 && data[1] == 0x32) {
      //  debugPrint("收到文件传输完成命令: 04 02");
      //}
    
      // Received command data: 34 32 ，反馈04 02文件传输完毕
      debugPrint("Received command data: ${data.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");
      // 处理WiFi模式下的文件上传指令并发送转换后的数据
      //_handleWiFiFileUploadCommands(data);
    }
  }
  
  
  // 通过3006命令通道发送数据
  Future<void> sendCommand(List<int> data) async {
    if (!_isCommandConnected || _commandSocket == null) {
      debugPrint("Command channel not connected");
      return;
    }

    try {
      _commandSocket!.add(data);
      await _commandSocket!.flush();
      debugPrint("Command sent: ${data.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");
    } on SocketException catch (e) {
      _handleCommandError(e);
      rethrow;
    }
  }
  
  void _handleCommandError(Object error) {
    _logError('Command channel error', error);
    _isCommandConnected = false;
  }

  void _handleCommandDisconnect() {
    debugPrint("Command channel disconnected");
    _isCommandConnected = false;
  }
  
  // 断开命令通道
  Future<void> disconnectCommandChannel() async {
    await _commandSocket?.close();
    _commandSocket = null;
    _isCommandConnected = false;
  }
  
  // region Resource Management
  void _handleStreamCancel() {
    if (!_responseController.hasListener && _responseController.isClosed) {
      _responseController.close();
    }
  }


  void dispose() {
    _responseController.close();
    disconnect();
    //super.dispose();
  }

  // region Logging
  void _logError(String message, Object error) {
    debugPrint("$message: ${error.toString()}");
    if (error is SocketException) {
      debugPrint("Socket error details: ${error.osError?.message}");
    }
  }
  // endregion
}

class ConnectionException implements Exception {
  final String message;
  ConnectionException(this.message);
  
  @override
  String toString() => 'ConnectionException: $message';
}


class HttpServerManager {
  static ServerSocket? _server;
  static File? _otaFile;
  
  static final StreamController<void> _transferCompleteController = StreamController.broadcast();
  static Stream<void> get transferComplete => _transferCompleteController.stream;

  // 获取本机WiFi IP
  static Future<String> getWifiIP() async {
    try {
      print('开始获取网络接口信息...');
      // 方法1：使用 network_info_plus
      final wifiIP = await NetworkInfo().getWifiIP();
      if (wifiIP != null && wifiIP.isNotEmpty) {
        return wifiIP;
      }
  
      // 方法2：回退到原生接口查询
      final interfaces = await NetworkInterface.list();
      for (var interface in interfaces) {
        for (var addr in interface.addresses) {
          if (addr.type == InternetAddressType.IPv4 && 
              addr.address.startsWith('192.168')) {
            return addr.address;
          }
        }
      }
  
      throw Exception('未找到有效的WiFi IP地址');
    } catch (e) {
      print('IP获取详细错误: $e');
      rethrow;
    }
  }
  
  
  static void server_func_8711(String ip) async {
    const int iport = 8082;
    
    globalOtaState = 'ota-8711';
    await stopServer();  // 关闭旧连接
    // 创建 HTTP 服务端  
    _server = await ServerSocket.bind(
      InternetAddress.anyIPv4, 
      iport, 
      shared: true
    ).catchError((e) {
      if (e is SocketException) {
        print('端口 $iport被占用口');
      }
      throw e;
    });  
    print("服务器已启动: http://$ip:$iport，等待设备连接.");
    
    // 获取文件大小  
    final fileSize = _otaFile!.lengthSync();  
    print('ota fileSize to send is $fileSize bytes.\n'); 

    // 处理客户端连接  
    _server!.listen((client) async {
      print('收到来自客户端 ${client.remoteAddress.address} 的连接');
      
      try {
        // 1. 构建响应头
        final header = _buildHttpResponseHeader(fileSize);
        client.add(header);

        // 2. 流式传输文件
        print('开始流式文件传输...');
        await _otaFile!.openRead().pipe(client);

        // 3. 记录传输完成
        print('OTA文件已传输完成至客户端 ${client.remoteAddress.address}');
      } catch (e) {
        print('传输错误: ${e.toString()}');
      } finally {
        await client.close();
      }
    });
  }
  
  
  static void server_func_3085(String ip) async {
    const int iport = 8083;
    
    globalOtaState = 'ota-3085';
    await stopServer();  // 关闭旧连接
    // 创建 HTTP 服务端  
    _server = await ServerSocket.bind(
      InternetAddress.anyIPv4, 
      iport, 
      shared: true
    ).catchError((e) {
      if (e is SocketException) {
        print('端口 $iport被占用口');
      }
      throw e;
    });  
    print("服务器已启动: http://$ip:$iport，等待设备连接.");
    
    // 处理客户端连接  
    _server!.listen((client) async {
      print('收到来自客户端 ${client.remoteAddress.address} 的连接');
      
      try {
        await handleClient(client);
      } catch (e) {
        print('传输错误: ${e.toString()}');
      } finally {
        await client.close();
      }
    });
  }

  static void server_func_202(String ip) async {
    const int iport = 8083;
    
    globalOtaState = 'ota-202';
    await stopServer();  // 关闭旧连接
    // 创建 HTTP 服务端  
    _server = await ServerSocket.bind(
      InternetAddress.anyIPv4, 
      iport, 
      shared: true
    ).catchError((e) {
      if (e is SocketException) {
        print('端口 $iport被占用口');
      }
      throw e;
    });  
    print("服务器已启动: http://$ip:$iport，等待设备连接.");
    
    // 处理客户端连接  
    _server!.listen((client) async {
      print('收到来自客户端 ${client.remoteAddress.address} 的连接');
      
      try {
        await handleClient(client);
      } catch (e) {
        print('传输错误: ${e.toString()}');
      } finally {
        await client.close();
      }
    });
  }
  
  
  // 处理客户端连接并发送 OTA 文件  
  static Future<void> handleClient(Socket client) async {  
    const int bufferSize = 2048; // 每次读取的缓冲区大小
    try {    
      final fileSize = _otaFile!.lengthSync(); 
      print('ota fileSize to send is $fileSize bytes.\n'); 
  
      // 打开文件流  
      final fileStream = _otaFile!.openSync(mode: FileMode.read);  
  
      // 创建缓冲区  
      final buffer = List<int>.filled(bufferSize, 0);  
  
      // 发送文件分块  
      int num = 0;
      while (true) {  
        // 按照 BUFFER_SIZE 大小读取文件  
        final bytesRead = fileStream.readIntoSync(buffer, 0, bufferSize);  
  
        // 检查是否到达文件末尾  
        if (bytesRead <= 0) {  
          break;  
        }  
  
        // 写入文件数据到客户端 (模仿 C 的 send)  
        await client.addStream(Stream.value(buffer.sublist(0, bytesRead)));  
        num++;
        print('bytes read=$bytesRead, Buffer Sent to client OK. Count: $num ');  
       
      }  
      fileStream.close();  
      print("OTA file $fileSize bytes sent successfully.");  
      // 延迟2秒触发传输完成事件
      Future.delayed(const Duration(seconds: 2), () {
        _transferCompleteController.add(null);
      });
    } catch (e) {  
      print("Error while handling client: $e");  
    } finally {  
      client.close(); // 关闭客户端链接  
    }  
  }
   
  // 构建 HTTP 响应头  
  static List<int> _buildHttpResponseHeader(int contentLength) {  
    final responseHeader = StringBuffer()  
      ..write('HTTP/1.1 200 OK\r\n')  
      ..write('Content-Type: application/octet-stream\r\n')  
      ..write('Content-Disposition: attachment; filename="ota_all.bin"\r\n')  
      ..write('Content-Length: $contentLength\r\n')  
      ..write('\r\n'); // 注意末尾的空行，表示响应头结束  
  
    return responseHeader.toString().codeUnits;  
  }

  
  // 停止服务器
  static Future<void> stopServer() async {
    await _server?.close();
    _server = null;
    
    // 清理OTA文件
    //if (_otaFile != null && await _otaFile!.exists()) {
    //  await _otaFile!.delete();
    //}
    print('服务器已关闭');
    
  }

  // 获取服务器状态
  static String get status {
    if (_server == null) return '未运行';
    return '运行中: ${_server!.address.address}:${_server!.port}';
  }

  // 添加资源清理方法
  static void dispose() {
    _transferCompleteController.close(); 
  	  //_logController.close();
  }
}


class OTAClient {
  static Socket? _socket;
  static StreamSubscription<List<int>>? _socketSub;
  static StreamSubscription<void>? _transferSub;
  // 通信协议配置
  static String _command = globalOtaState; //'ota-8711\n'; // 指令末尾添加换行符
  static const int _port = 8084;                 // 目标端口
  static const Duration _timeout = Duration(seconds: 20); // 连接超时时间
  static const Duration _dialogDelay = Duration(milliseconds: 1500); // 提示框自动关闭延迟
  static String _command_ok = '$globalOtaState-ok';
  //static String _command_fail = globalOtaState + '-fail'
  
  static void setOtaParam(String cmd) {
    _command = cmd;
    _command_ok = '$cmd-ok';
  }
  
  static Future<void> cleanUp() async {
    await _socketSub?.cancel();   // 取消订阅
    await _transferSub?.cancel(); // 取消传输订阅
    _socketSub = null;
    _transferSub = null;
  
    await _socket?.close();       // 关闭Socket
    _socket?.destroy();
    _socket = null;
  }
  
  static void showOtaDialog(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => _buildLoadingDialog(),
    );
  }
  
  
  static Future<void> connectOtaServer({
    required BuildContext context,
    //required VoidCallback onComplete,
  }) async {
   
    try {
      print('OTA Client开始连接server ${WiFiManager._serverIP}:$_port...');
      // 1. 建立Socket连接
     _socket = await Socket.connect(WiFiManager._serverIP, _port, timeout: _timeout)
        ..setOption(SocketOption.tcpNoDelay, true);
      print('已连接到服务器: ${_socket!.remoteAddress}:${_socket!.remotePort}'); 
      
    } catch (e) {
      print('连接异常: $e');
      if (context.mounted) {
        Navigator.of(context).pop(); // 关闭加载对话框
      }
    }
  }

  
  static Future<void> sendOtaCmd({
    required BuildContext context,
    required VoidCallback onComplete,
  }) async {
    
    try {
     
      await cleanUp();
      await Future.delayed(Duration(milliseconds: 2000)); // 确保资源释放

      await connectOtaServer( context: context, );
      
      // 发发送OTA指令
      _socket!.write(_command);
      await _socket!.flush();
      print('OTA Client已经发送指令: $_command');
      
      // 监听文件传输完成事件
      _transferSub = HttpServerManager.transferComplete.listen((_) {
        _socketSub?.cancel(); // 关闭socket监听
        //_socket!.destroy();
        //cleanUp();
        _transferSub?.cancel(); // 取消自身订阅
        print('HttpServerManager transfer Complete ok.');
        if (context.mounted) {
          Navigator.of(context).pop();
          print('显示OTA下载成功提示框');
          _handleResponse(
            context: context,
            response: _command_ok,
            onComplete: onComplete,
          );
        }
      });

      // 3. 接收并解析响应
      print('等待服务器响应...'); 
      final StringBuffer buffer = StringBuffer(); 
      _socketSub = _socket!.listen(  
        (data) {  
          buffer.write(utf8.decode(data)); // Append data to buffer  
          final currentResponse = buffer.toString().trim();
          // 响应内容检查
          //if (currentResponse.contains('ota-8711-ok')) {
          if (currentResponse.contains(_command_ok)) {
            _transferSub?.cancel();  // 收到有效响应时取消传输订阅
            print('收到有效响应$_command_ok，主动关闭连接');
            _socketSub?.cancel();
            //_socket!.destroy(); // 主动关闭连接触发onDone
            //cleanUp();
            
            if (context.mounted) {
              final response = buffer.toString().trim();
              Navigator.of(context).pop();
              print('显示OTA下载成功提示框');
              _handleResponse(
                context: context,
                response: response,
                onComplete: onComplete,
              );
            } 
          }
        },  
        onDone: () {  
          _transferSub?.cancel();
          _socketSub?.cancel();
        },  
        onError: (error) {  
          _transferSub?.cancel();
          _socketSub?.cancel();
          print("Socket error: $error");  
          if (context.mounted) {
            Navigator.of(context).pop();
            _handleError(
              context: context,
              error: error.toString(),
              onComplete: onComplete,
            );
          }  
        },  
        cancelOnError: true,  
      ); 
     
    } catch (e) {
      print('OTA Client发送指令异常: $e');
      if (context.mounted) {
        Navigator.of(context).pop(); // 关闭加载对话框
        _handleError(
          context: context,
          error: e.toString(),
          onComplete: onComplete,
        );
      }
    }
  }

  /// 构建加载中的对话框UI
  static Widget _buildLoadingDialog() {
    return AlertDialog(
      title: Text('版本更新',style: const TextStyle(fontSize: 20,)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('正在进行 $globalOtaState文件下载...', style: const TextStyle(fontSize: 14,)),
        ],
      ),
    );
  }

  /// 处理服务器响应
  static void _handleResponse({
    required BuildContext context,
    required String response,
    required VoidCallback onComplete,
  }) {
    //final isSuccess = response.contains('ota-8711-ok');
    final isSuccess = response.contains(_command_ok);
    // 根据globalOtaState生成消息前缀
    final messagePrefix = globalOtaState == 'ota-8711' ? '固件升级' : '文件下载';
    // 动态颜色逻辑
    final successColor = globalOtaState == 'ota-8711' 
      ? Colors.green  // ota-8711专用绿色
      : const Color.fromARGB(255, 73, 110, 133); // 其他状态原色

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Icon(
          isSuccess ? Icons.check_circle : Icons.error_outline,
          //color: isSuccess ? const Color.fromARGB(255, 73, 110, 133) : Colors.red,
          color: isSuccess ? successColor : Colors.red,
          size: 48,
        ),
        content: Container(  
          // 设置最大高度，限制垂直高度  
          constraints: BoxConstraints(  
            maxHeight: 50, // 设置你想要的最大高度  
          ),  
          child: Center( // 使用 Center 小部件居中内容  
            child: Text(  
              //isSuccess ? '$globalOtaState文件下载成功!' : '$globalOtaState文件下载失败: $response',  
              isSuccess ? '$globalOtaState$messagePrefix成功!' : '$globalOtaState$messagePrefix失败: $response',
              style: const TextStyle(fontSize: 14),  
              textAlign: TextAlign.center, // 可选：居中对齐文本  
            ),  
          ),  
        ),
      ),
    );
    // 自动关闭对话框并执行回调
    if(_command_ok == 'ota-8711-ok'){
      Future.delayed(_dialogDelay, () {
        if (context.mounted) Navigator.of(context).pop();
        onComplete();
      });
    }
      
  }

  /// 处理通信错误
  static void _handleError({
    required BuildContext context,
    required String error,
    required VoidCallback onComplete,
  }) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Icon(Icons.warning_amber, color: Colors.orange, size: 48),
        content: Text('通信异常: ${_formatError(error)}'),
      ),
    );

    // 自动关闭对话框并执行回调
    Future.delayed(_dialogDelay, () {
      if (context.mounted) Navigator.of(context).pop();
      onComplete();
    });
  }

  /// 格式化错误信息
  static String _formatError(String error) {
    const errorMap = {
      'Connection refused': '连接被拒绝',
      'TimeoutException': '连接超时',
      'SocketException': '网络不可用',
    };

    return errorMap[error] ?? '未知错误 ($error)';
  }
}