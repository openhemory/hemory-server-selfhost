import 'package:flutter/material.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';  
import 'package:permission_handler/permission_handler.dart'; 
import 'package:path_provider/path_provider.dart'; 
import 'dart:async';  
import 'dart:io';  
import 'SendCommandResult.dart';
import 'globals.dart';
import 'recording_service.dart'; 
import 'home_screen.dart';  
import 'package:intl/intl.dart';  
import 'dart:convert'; 
import 'main.dart';
import 'wifi_manager.dart';
import 'package:flutter/foundation.dart';
import 'dart:math';
import 'settings_manager.dart';
import 'api_service.dart';
import 'package:crypto/crypto.dart';


typedef ConnectionListener = void Function(bool connected);  

class BluetoothManager with ChangeNotifier{  
  // 单例模式  
  static final BluetoothManager _instance = BluetoothManager._internal();  
  final FlutterReactiveBle ble = FlutterReactiveBle();  
  final ValueNotifier<bool> _isAutoConnecting = ValueNotifier(false); // 定时器状态
  ValueNotifier<bool> get isAutoConnecting => _isAutoConnecting; // 获取定时器状态
  
  Timer? _autoConnectTimer; // 定时器
  
  double  _totalBytes = 0;
  double  _receivedBytes = 0;
  final Stopwatch _transferStopwatch = Stopwatch();
  //List<Map<String, dynamic>> _currentUploadFiles = [];
  
  final WiFiManager _wifiManager = WiFiManager();
  bool _useWiFiChannel = false;
  // 添加连接状态通知器
  final ValueNotifier<bool> wifiChannelNotifier = ValueNotifier(false);
  bool get isUsingWiFiChannel => _useWiFiChannel;
  bool _abortUpload = false;  // 上传中断标志
  StreamSubscription<List<int>>? _wifiFileSubscription;

  DiscoveredDevice? _connectedDevice;  
  StreamSubscription<ConnectionStateUpdate>? _connectionSubscription;  
  StreamSubscription<List<int>>? _audioSubscription;  
  StreamSubscription<List<int>>? _feedbackSubscription;  
  StreamSubscription<List<int>>? _feedbackTuneSubscription; 
  StreamSubscription<List<int>>? _fileSubscription; 
  
  // 添加WiFi命令订阅
  StreamSubscription<List<int>>? _wifiCommandSubscription;

  // 用于存储监听器的列表  
  final List<void Function(List<int>)> _feedbackListeners = []; 

  // 存储连接状态监听器  
  final List<ConnectionListener> _connectionListeners = [];

  final ValueNotifier<bool> connectionStatusNotifier = ValueNotifier(false); // 添加公共的 ValueNotifier
  // 自动连接状态通知器
  final ValueNotifier<bool> autoConnectingNotifier = ValueNotifier(false);

  // 在类中添加状态标记
  bool _isSubscribingAudio = false;

  // 当前连接状态  
  bool _isConnected = false;
  // 添加连接状态监听器  
  void addConnectionListener(ConnectionListener listener) {  
    _connectionListeners.add(listener);  
  } 
  // 更新连接状态  
  void updateConnectionStatus(bool connected) {  
    if (_isConnected != connected) {  
      _isConnected = connected;  
      if (!connected) {
        _cancelSubscriptions(); // 断开连接时取消所有订阅
        
        // 如果正在录音，强制停止录音
        if (audioRunState == 1) {  
          _forceStopRecordingOnDisconnect();  
        }
      }

      connectionStatusNotifier.value = connected;
      // 通知所有监听器  
      for (final listener in _connectionListeners) {  
        listener(connected);  
      }  
    }  
  }  
  
   
  void _forceStopRecordingOnDisconnect() async {
    print("蓝牙断开，强制停止录音");
    // 关闭本地录音文件
    String? filePath = "";
    if(globalRecordMode != "仅录音" || globalRealRecMode){
      print("获取filePath: $filePath");
      filePath =_audioFilePathTemp; // _audioFile?.path;  // 获取文件路径 
      _closeAudioFile(); // 停止写入并关闭文件流 
    }
        
    // 通知UI层录音已中断
    if (onRecordingStateChanged != null) {
      print("录音filePath: $filePath");
      onRecordingStateChanged!(
        false,          // isRecording
        filePath,       // filePath
        0x03,           // 新增状态码：蓝牙断开强制停止
        fileindex,      // 当前文件索引
        'disconnected', // 特殊标记
        CallbackValid
      );
    }
    
    audioRunState = 0;
  }
  
  // 启动自动连接定时器
  void startAutoConnectTimer(bool immediate) async {
    //_autoConnectTimer?.cancel();  // 如果定时器已经存在，先取消
    
    if (_autoConnectTimer?.isActive ?? false) {  // 如果定时器已存在，直接返回
      print("自动连接定时器已在运行");
      return;
    }
    
    print("启动自动连接...");
    await Future.delayed(const Duration(milliseconds: 500));
    
    if (immediate) { 
      if (!_isConnected && await _isDeviceInfoFileExists()) {  
         print("启动自动连接 try Auto Connect immediatelly...");
        await tryAutoConnect();
        autoConnectingNotifier.value = true;  
        //_isConnecting = true;  
      }  
    }
    // 每隔 5 秒尝试自动连接
    _autoConnectTimer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      print("启动自动连接定时器，间隔5秒");
      if (!_isConnected && await _isDeviceInfoFileExists()) {
         print("启动自动连接 try Auto Connect...");
        await tryAutoConnect();
        autoConnectingNotifier.value = true;
        //_isConnecting = true;
      } else {
        // 如果连接成功或文件不存在，停止定时器
        timer.cancel();
        _isAutoConnecting.value = false;
      }
    });
  }
  
  // 停止自动连接定时器
  void stopAutoConnectTimer() {
    _autoConnectTimer?.cancel();
    autoConnectingNotifier.value = false; // 更新定时器状态
  }
  
  // 检查 devConnect.txt 文件是否存在
  Future<bool> _isDeviceInfoFileExists() async {
    final directory = await getExternalStorageDirectory();
    final file = File('${directory!.parent.path}/devConnect.txt');
    return await file.exists();
  }

  // 管理响应的 Completer  
  Completer<List<int>>? _responseCompleter; 

  final Uuid targetServiceUuid = Uuid.parse("6e400001-b5a3-f393-e0a9-e50e24dcca9e");  
  final Uuid commandCharacteristicUuid = Uuid.parse("6e400003-b5a3-f393-e0a9-e50e24dcca9e");  
  final Uuid responseCharacteristicUuid = Uuid.parse("6e400002-b5a3-f393-e0a9-e50e24dcca9e");  
  final Uuid audioCharacteristicUuid = Uuid.parse("6e400004-b5a3-f393-e0a9-e50e24dcca9e"); 
  final Uuid fileCharacteristicUuid = Uuid.parse("6e400006-b5a3-f393-e0a9-e50e24dcca9e"); 
  final Uuid otaFileCharacteristicUuid = Uuid.parse("6e400005-b5a3-f393-e0a9-e50e24dcca9e"); 
  final Uuid commandCharacteristicTuneUuid = Uuid.parse("6e400008-b5a3-f393-e0a9-e50e24dcca9e");  // 调测通道发送指令
  final Uuid responseCharacteristicTuneUuid = Uuid.parse("6e400009-b5a3-f393-e0a9-e50e24dcca9e"); // 调测通道接收指令

  File? _audioFile;  
  IOSink? _audioSink;
  String _audioFilePathTemp = ''; 
  
  File? _audioFileFromFile;  
  IOSink? _audioSinkFromFile; 
  
  final StreamController<int> _otaProgressController = StreamController.broadcast();
  Stream<int> get otaProgressStream => _otaProgressController.stream;

  
  // 获取当前时间并格式化为时分秒  
  String getCurrentTimeString() {  
    DateTime now = DateTime.now();  
    return '${now.hour.toString().padLeft(2, '0')}' // 小时  
         '${now.minute.toString().padLeft(2, '0')}' // 分钟  
         '${now.second.toString().padLeft(2, '0')}'; // 秒  
  }  
  // 创建文件名  
  //late String _uploadFilename = 'upload_file.pcm';
  late String uploadFilename = 'upload_file_${getCurrentTimeString()}.asr';
  int fileindex = 0;
  
  int audioRunState = 0; // 0-idle; 1-record; 2-upload
  int CallbackValid = 0;
  
  // 用于缓存数据包  
  final List<int> _cachedData = []; 
  bool _isWaitingForNextPacket = false; // 标记是否需要等待后续数据包  
  int _accumulatedSecondByte = 0; // 累加的第二个字节值 
  Timer? _timeoutTimer; // 超时计时器 
  
  // 添加反馈监听器  
  void addFeedbackListener(void Function(List<int>) listener) {  
    _feedbackListeners.add(listener);  
  } 
  // 移除反馈监听器  
  void removeFeedbackListener(void Function(List<int>) listener) {  
    _feedbackListeners.remove(listener);  
  }  
  
  void setAudioReceivedCallback( int flag ) {  
    // 将 onAudioReceivedCallback 设置为 null  
    CallbackValid = flag;  
  } 
  
  void setUploadFilename( String filename ){
    uploadFilename = filename;
  }
  
  bool getBluetoothConnectStatus()
  {
    //if (_connectedDevice == null) {
    if (_isConnected == false) {
      return false;
    }else{
      return true;
    }
  }
  
  // 生成 6 字节随机数（普通随机版本）
  Uint8List generateRandomBytes() {
    final random = Random();
    final bytes = Uint8List(6);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = random.nextInt(256);
    }
    return bytes;
  }
  
  
  Future<void> _saveConnectedDeviceInfo() async {
    if (_connectedDevice == null) return;
    
    final directory = await getExternalStorageDirectory();
    final fileSnid = File('${directory!.parent.path}/snid.ini');
    
    if(await _isDeviceInfoFileExists()) {
      if (await fileSnid.exists()) {
                
        updateConnectionStatus(true); 
        
      }else{
        print("snid文件不存在.");
        // 清除保存的设备信息
        final filetxt = File('${directory.parent.path}/devConnect.txt');
        await filetxt.delete();
        await disconnectDevice();
      }        
      return;   
    }    
    updateConnectionStatus(true);
    // 生成普通随机字节(6字节)
    final regularBytes = generateRandomBytes();   
    await Future.delayed(const Duration(milliseconds: 50));
    // 构建设备绑定命令
    List<int> bindCmd = [0x0b, 0x01];  //更新版本号, LED指示
    await _sendBluetoothCommand(bindCmd);
    print("设备绑定成功."); 
    final file = File('${directory.parent.path}/devConnect.txt');
    await file.writeAsString( '${_connectedDevice!.id}|${_connectedDevice!.name}', flush: true);
    print("已经将蓝牙id等信息写入文件devConnect.txt.");
    await fileSnid.writeAsString( '$regularBytes', flush: true);
    print("已经写入文件snid.ini: $regularBytes.");
    //updateConnectionStatus(true); 
      
    final apiService = ApiService();
    final result = await apiService.addBleInfo(
      bleName: _connectedDevice!.name,
      deviceType: globalDeviceType,
      deviceId: _connectedDevice!.id,
      snid: regularBytes,
    );
    if (result.success) {
      print("绑定信息更新server成功");
    } else {
      print("绑定信息更新server失败: ${result.error}");
      if (result.serverCode != null) {
        print("服务器错误码: ${result.serverCode}");
      }
    }
    await Future.delayed(const Duration(milliseconds: 50));
  }
  
  
  Future<DiscoveredDevice?> _loadConnectedDeviceInfo() async {
    final directory = await getExternalStorageDirectory();
    final file = File('${directory!.parent.path}/devConnect.txt');
    if (await file.exists()) {
      final contents = await file.readAsString();
      final parts = contents.split('|');
      if (parts.length == 2) {
        return DiscoveredDevice(
          id: parts[0],
          name: parts[1],
          serviceData: const {},
          serviceUuids: const [],
          manufacturerData: Uint8List(0), // 使用一个空的 Uint8List,
          rssi: 0
        );
      }
    }
    return null;
  }
  
  Future<void> tryAutoConnect() async {
    final device = await _loadConnectedDeviceInfo();
    if (device != null) {
      await connectDevice(device);
    }
  }
  
  
  //通过蓝牙传输OTA文件
  Future<bool> sendOtaFileOverBluetooth(
    String moduleType, 
    File otaFile,
    BuildContext context,
  ) async {
    try {
      // 计算文件MD5
      final fileBytes = await otaFile.readAsBytes();
      //const md5Hash = 'd87b0caa09df71855b5925cd2c8d9b4a';
      final md5Hash = md5.convert(fileBytes);
      final md5Bytes = _hexToBytes(md5Hash.toString());
      // 准备OTA传输
      final prepareCmd = _buildOtaPrepareCommand(moduleType, md5Bytes);
      final prepareResponse = await sendCommand(prepareCmd);
      
      if (prepareResponse.response == null || 
          prepareResponse.response!.length < 2 ||
          prepareResponse.response![0] != 0xF6 || 
          prepareResponse.response![1] != 0x01) {
        throw Exception("设备准备OTA失败");
      }
      
      // 分块传输文件
      const chunkSize = 500; // 每包500字节
      int offset = 0;
      int totalSize = fileBytes.length;
      
      final otaCharacteristic = QualifiedCharacteristic(
        serviceId: targetServiceUuid,
        characteristicId: otaFileCharacteristicUuid,
        deviceId: _connectedDevice!.id,
      );
      
      while (offset < totalSize) {
        final end = (offset + chunkSize) < totalSize ? offset + chunkSize : totalSize;
        final chunk = fileBytes.sublist(offset, end);
        
        //await ble.writeCharacteristicWithoutResponse(
        await ble.writeCharacteristicWithResponse(
          otaCharacteristic,
          value: chunk,
        );        
        offset = end;
        print("OTA文件蓝牙send 500 bytes success.");
       
      }
      
      // 发送结束命令
      final finishCmd = [0xF6, 0x02];
      final finishResponse = await sendCommand(finishCmd);
      
      if (finishResponse.response == null || 
          finishResponse.response![0] != 0xF6 || 
          finishResponse.response![1] != 0x02) {
        throw Exception("设备校验OTA文件失败");
      }
      print("OTA文件蓝牙下载成功.");
      return true;
    } catch (e) {
      print("蓝牙OTA传输失败: $e");
      return false;
    } finally {
      //if (context.mounted) Navigator.of(context).pop();
    }
  }
  
  
  List<int> _buildOtaPrepareCommand(String moduleType, List<int> md5Bytes) {
    return [
      0xF6, 
      moduleType == "202" ? 0x00 : 
      moduleType == "3085" ? 0x01 :
      moduleType == "8711" ? 0x04 : 0x01, // Default to 0x01 if unknown type
      ...md5Bytes
    ];
  }
  
  // 十六进制字符串转字节数组
  List<int> _hexToBytes(String hexString) {
    final result = <int>[];
    for (int i = 0; i < hexString.length; i += 2) {
      final byteStr = hexString.substring(i, i + 2);
      result.add(int.parse(byteStr, radix: 16));
    }
    return result;
  }
  
    
  String formatFileName(String fileName) {
    // 检查空值或无效文件名
    if (fileName.isEmpty || !fileName.contains('_') || fileName.length < 15) {
      return "未知时间";
    }
    
    try {
      // 去掉文件扩展名
      String baseName = fileName.split('.')[0];
      
      // 验证基础格式（至少需要15字符：8位日期 + 1位下划线 + 6位时间）
      if (baseName.length < 15) {
        return "未知时间";
      }
      
      // 提取日期和时间部分
      String datePart = baseName.substring(0, 8);
      String timePart = baseName.substring(9, 15); // 取第9-14位（6位时间）
      
      // 格式化日期
      String formattedDate = '${datePart.substring(0, 4)}-${datePart.substring(4, 6)}-${datePart.substring(6, 8)}';
      
      // 格式化时间
      String formattedTime = '${timePart.substring(0, 2)}:${timePart.substring(2, 4)}:${timePart.substring(4, 6)}';
      
      return '$formattedDate $formattedTime';
    } catch (e) {
      print("格式化文件名出错: $e");
      return "未知时间";
    }
  }
  
  String formatDurationSec(int durationInSeconds) {  
    // 创建一个 Duration 对象  
    Duration duration = Duration(seconds: durationInSeconds);  
    // 计算小时、分钟和秒  
    String hours = duration.inHours.toString().padLeft(2, '0');  
    String minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');  
    String seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');  
  
    // 返回格式化后的字符串  
    return '$hours:$minutes:$seconds';  
  }
   
  /*Future<bool> waitForUploadCompletion(String devFilePath) async {  
    final completer = Completer<bool>();  
    bool isListenerAdded = false; // 标记监听器是否已添加  
  
    // 定义一个监听器函数，用于捕获 _handleFeedback 的回调  
    void handleFeedbackListener(List<int> data) {  
      try {  
        // 捕获具体的反馈内容  
        if (data[0] == 0x04 && data[1] == 0x02) {  
          if (devFilePath == BluetoothManager().uploadFilename) {  
            print("反馈满足条件：data[0] == 0x04 && data[1] == 0x02，且文件名匹配");  
            completer.complete(true);  
          } else {  
            print("反馈满足条件，但文件名不匹配：devFilePath = $devFilePath, uploadFilename = ${BluetoothManager().uploadFilename}");  
            completer.complete(false);  
          }  
        }  
      } catch (e, stacktrace) {  
        print("处理反馈回调时发生异常: $e\n$stacktrace");  
        if (!completer.isCompleted) {  
          completer.complete(false); // 遇到错误时以安全方式完成  
        }  
      }  
    }  
  
    try {  
      // 检测蓝牙状态，如果当前蓝牙连接已经断开，直接返回 false  
      if (_isConnected == false) {  
        print("蓝牙已经断开，无法等待上传完成");  
        return false;  
      }  
  
      // 注册监听器，仅在蓝牙连接正常时添加  
      BluetoothManager().addFeedbackListener(handleFeedbackListener);  
      isListenerAdded = true;  
  
      // 超时处理：如果超过 300 秒（5 分钟）未满足条件，则返回 false  
      Future.delayed(const Duration(seconds: 300), () {  
        if (!completer.isCompleted) {  
          print("等待反馈超时");  
          completer.complete(false);  
        }  
      });  
  
      // 等待完成  
      final result = await completer.future;  
      return result;  
    } catch (e, stacktrace) {  
      // 捕获蓝牙失败或其他异常  
      print("等待上传完成时异常: $e\n$stacktrace");  
      return false;  
    } finally {  
      // 确保总是移除监听器，防止内存泄漏  
      if (isListenerAdded) {  
        BluetoothManager().removeFeedbackListener(handleFeedbackListener);  
      }  
    }  
  }*/
  // 修改 waitForUploadCompletion 方法，支持通道切换
  Future<bool> waitForUploadCompletion(String devFilePath) async {  
    final completer = Completer<bool>();  
    bool isListenerAdded = false;
    bool isWiFiListenerAdded = false;
    bool channelSwitched = false;
    //StreamSubscription<bool>? channelSubscription; // 声明为可为空的 StreamSubscription
  
    // 定义蓝牙监听器
    void handleBluetoothFeedbackListener(List<int> data) {  
      try {  
        if (data[0] == 0x04 && data[1] == 0x02) {  
          if (devFilePath == BluetoothManager().uploadFilename) {  
            print("蓝牙通道：收到文件传输完成反馈");  
            if (!completer.isCompleted) {
              completer.complete(true);  
            }
          }
        }  
      } catch (e, stacktrace) {  
        print("处理蓝牙反馈回调时发生异常: $e\n$stacktrace");  
        if (!completer.isCompleted) {  
          completer.complete(false);
        }  
      }  
    }
  
    // 定义WiFi监听器
    void handleWiFiFeedbackListener(List<int> data) {
      try {
        //if (data.isNotEmpty && data[0] == 0x04 && data[1] == 0x02) {
        if (data.isNotEmpty && data[0] == 0x34 && data[1] == 0x32) {
          print("WiFi通道：收到文件传输完成反馈");
          if (!completer.isCompleted) {
            completer.complete(true);
          }
        }
      } catch (e, stacktrace) {
        print("处理WiFi反馈回调时发生异常: $e\n$stacktrace");
        if (!completer.isCompleted) {
          completer.complete(false);
        }
      }
    }
    
    // 用于监听通道切换的回调
    void handleChannelSwitch() {
      if (wifiChannelNotifier.value && !channelSwitched) {
        print("检测到通道切换到WiFi，重新注册监听器");
        channelSwitched = true;
    
        // 取消蓝牙监听
        if (isListenerAdded) {
          BluetoothManager().removeFeedbackListener(handleBluetoothFeedbackListener);
          isListenerAdded = false;
        }
    
        // 注册WiFi监听
        if (!isWiFiListenerAdded) {
          _wifiManager.commandStream.listen(handleWiFiFeedbackListener);
          isWiFiListenerAdded = true;
        }
      }
    }
    
  
    try {  
      // 检测蓝牙状态，如果当前蓝牙连接已经断开，直接返回 false  
      if (_isConnected == false && !_useWiFiChannel) {  
        print("蓝牙已经断开，无法等待上传完成");  
        return false;  
      }
  
      // 根据当前通道类型注册相应的监听器
      if (_useWiFiChannel) {
        // WiFi模式：监听WiFi命令通道
        _wifiManager.commandStream.listen(handleWiFiFeedbackListener);
        isWiFiListenerAdded = true;
        print("已注册WiFi文件传输完成监听器");
      } else {
        // 蓝牙模式：监听蓝牙反馈
        BluetoothManager().addFeedbackListener(handleBluetoothFeedbackListener);  
        isListenerAdded = true;
        print("已注册蓝牙文件传输完成监听器");
      }
  
      // 添加通道切换监听
      wifiChannelNotifier.addListener(handleChannelSwitch);
  
      // 超时处理：如果超过 300 秒（5 分钟）未满足条件，则返回 false  
      Future.delayed(const Duration(seconds: 300), () {  
        if (!completer.isCompleted) {  
          print("等待反馈超时");  
          completer.complete(false);  
        }  
      });  
  
      // 等待完成  
      final result = await completer.future;  
      return result;  
    } catch (e, stacktrace) {  
      print("等待上传完成时异常: $e\n$stacktrace");  
      return false;  
    } finally {  
      // 确保总是移除监听器，防止内存泄漏  
      if (isListenerAdded) {  
        BluetoothManager().removeFeedbackListener(handleBluetoothFeedbackListener);  
      }
      // 取消通道切换监听
      //channelSubscription?.cancel();
      // 移除通道切换监听
      wifiChannelNotifier.removeListener(handleChannelSwitch);
    }  
  }

  
  Future<List<int>> _sendBluetoothCommand(List<int> command) async {  
    // 调用蓝牙管理器发送命令并接收返回值  
    final SendCommandResult response = await sendCommand(command); 
    //await response.ShowCommandFeedback(context, response);

    // 检查 response 是否为 null  
    if (response.status == CommandStatus.success) {
      return response.response ?? []; // 如果 response 为 null，返回空列表 
    } else {  
      return []; 
    }  
  } 
  
  Future<void> _loadSettings() async {  
    final settingsManager = SettingsManager();  
    Map<String, String> settings = await settingsManager.loadSettings();  
    globalRecordMode = settings['recordMode'] ?? "仅录音"; // 从设置中获取录音模式  
    print("globalRecordMode : $globalRecordMode.");     
  } 
  
  
  // 等待WiFi命令通道的特定响应
  Future<List<int>> _waitForWiFiResponse(int command, Duration timeout) async {
    final completer = Completer<List<int>>();
    StreamSubscription<List<int>>? subscription;
    Timer? timeoutTimer;
  
    try {
      subscription = _wifiManager.commandStream.listen((data) {
        if (data.isNotEmpty && data[0] == command) {
          if (!completer.isCompleted) {
            completer.complete(data);
          }
        }
      });
  
      timeoutTimer = Timer(timeout, () {
        if (!completer.isCompleted) {
          completer.complete([]);
        }
      });
  
      return await completer.future;
    } finally {
      subscription?.cancel();
      timeoutTimer?.cancel();
    }
  }
    
  
  // 等待WiFi模式下的文件上传完成
  Future<bool> _waitForWiFiUploadCompletion(String fileName) async {
    final completer = Completer<bool>();
    StreamSubscription<List<int>>? subscription;
    Timer? timeoutTimer;
  
    try {
      subscription = _wifiManager.commandStream.listen((data) {
        // 检查是否是文件传输完成的命令 (0x04 0x02)
        if (data.isNotEmpty && data[0] == 0x34 && data[1] == 0x32) {
          print("通过WiFi命令通道收到04 02文件传输完成反馈");
          if (!completer.isCompleted) {
            completer.complete(true);
          }
        }
      });
  
      timeoutTimer = Timer(const Duration(seconds: 300), () {
        if (!completer.isCompleted) {
          print("等待WiFi上传文件完成超时");
          completer.complete(false);
        }
      });
  
      return await completer.future;
    } finally {
      subscription?.cancel();
      timeoutTimer?.cancel();
    }
  }
  
  
  Future<void> startGlobalUpload() async {
    final uploadManager = UploadManager();
    try {
     
      await Future.delayed(const Duration(milliseconds: 100));  

      _abortUpload = false; // 重置中断标志

      // 获取设备文件列表 (使用新协议 0xB1，支持更完整的文件列表)
      final response = await _sendBluetoothCommand([0xB1]);
      if (response.isEmpty || response[0] != 0xB1) {
        throw Exception("获取文件列表失败");
      }
      // 解析文件列表
      final fileCount = response[1];
      if (fileCount == 0 || fileCount == 255) {
        print("没有需要上传的文件");
        return;
      }
      
      List<Map<String, dynamic>> files = [];
      int offset = 2;
      double totalDuration = 0;
      
      for (int i = 0; i < fileCount; i++) {
        final index = response[offset];
        final duration = (response[offset + 1] << 8) + response[offset + 2];
        final nameLength = response[offset + 3];
        final fileNameBytes = response.sublist(offset + 4, offset + 4 + nameLength);
        final name = utf8.decode(fileNameBytes);
        
        // 跳过无效文件名
        if (name.isEmpty || name.length < 15 || !name.contains('_')) {
          print("跳过无效文件名: $name");
          offset += 4 + nameLength;
          continue;
        }
  
        // 文件类型过滤
        if (!name.toLowerCase().endsWith('.asr')) {
          print("跳过非asr文件: $name");
          offset += 4 + nameLength; // 仍然需要移动offset
          continue; // 跳过后续处理
        }

        files.add({
          'index': index,
          'duration': duration,
          'name': name,
          'nameLength': nameLength,
          'fileNameBytes': fileNameBytes,
        });
      
        totalDuration += duration;
        offset += 4 + nameLength;
      }
      
      // 过滤后再次检查文件数量
      if (files.isEmpty) {
        print("没有需要上传的asr文件");
        return;
      }
      
      _totalBytes = totalDuration * 4096;
      _receivedBytes = 0;
      _transferStopwatch.reset();
      _transferStopwatch.start();
      
      // 初始化上传状态
      uploadManager.updateState(
        isUploading: true,
        currentIndex: 0,
        totalFiles: files.length,
        progress: 0,
        speed: "0 KB/S",
      );
      
      // 开始创建文件录音卡
      for (int i = 0; i < files.length; i++) {
        final file = files[i];
        final fileName = file['name'];
        // 创建录音卡片
        final formattedTime = formatFileName(fileName);
        final duration = formatDurationSec(file['duration']);
        await RecordingService().createRecordCard(formattedTime, duration, fileName);
      }
      print("文件录音卡创建完毕.");
      
      // 开始逐个上传文件
      for (int i = 0; i < files.length; i++) {
        if (!uploadManager.isUploading) { break; }// 允许取消上传
        if (_abortUpload) {
          print("上传被中断");
          break;
        }
        final file = files[i];
        final fileName = file['name'];
      
        // 更新当前上传文件索引
        uploadManager.updateState(currentIndex: i + 1);
        final formattedTime = formatFileName(fileName);      
        // 设置上传文件名
        setUploadFilename(fileName);
    
        try {
          bool success = false;
          // 构建上传命令
          List<int> uploadCmd = [0x04, file['nameLength'], ...file['fileNameBytes']];
          
          if (_useWiFiChannel) {  
            // 通过WiFi命令通道发送上传命令
            await _wifiManager.sendCommand(convertToHexAscii(uploadCmd));
            print("通过WiFi命令通道发送上传命令: $uploadCmd");
            List<int> data =[0x04, 0x01];
            uploadFileDealwith(data);
            // 使用支持通道切换的等待方法
            success = await waitForUploadCompletion(fileName);
          } else {  
            // 通过蓝牙通道发送上传命令
            List<int> uploadResponse = await _sendBluetoothCommand(uploadCmd);
            if (uploadResponse.isNotEmpty && uploadResponse[0] == 0x04 && uploadResponse[1] == 0x01) {
              print("开始上传文件: $fileName");
              // 使用支持通道切换的等待方法
              success = await waitForUploadCompletion(fileName);
            }
          }
            
          if (success) { 
            print("设备文件[$fileName]上传success.");
            // 文件上传成功后更新录音卡状态  
            await RecordingService().updateRecordCard(formattedTime, fileName);
            // 删除设备端文件
            if(globalTestFlag == false){
              List<int> command = [0x05, file['nameLength'], ...file['fileNameBytes']];
              if (_useWiFiChannel) {
                await Future.delayed(const Duration(milliseconds: 100)); 
                // WiFi模式下通过WiFi命令通道删除, 8711收到打印如下：
                // 5B 24 5D 5B 53 4B 54 5D 5B 44 41 54 41 5D 5B 31 5D 5B 36 33 5D 3A 
                // 30 35 20 31 33 20 33 32 20 33 30 20 33 32 20 33 35 20 33 30 20 33 39 20 33 32 20 33 39 20 35 66 20 33 31 20 33 38 20 33 31 20 33 39 20 33 31 20 33 34 20 32 65 20 36 31 20 37 33 20 37 32 0A 0D 0A
                //转换成字符串：[$][SKT][DATA][1][63]:
                //05 13 32 30 32 35 30 39 32 39 5f 31 38 31 39 31 34 2e 61 73 72\n\r\n  ( 转换成文件名是：20250929_181914.asr)
                await _wifiManager.sendCommand(convertToHexAscii(command));
                print("通过WiFi删除设备文件command[$command] sent.");
                // 等待设备响应
                await _waitForWiFiResponse(0x35, Duration(seconds: 3));
                //await Future.delayed(const Duration(milliseconds: 100));
              } else {
                // 蓝牙模式下通过蓝牙删除
                await BluetoothManager().sendCommand(command);
                print("删除设备文件command[$command] sent.");
              }
            }
          } else {
            print("文件上传失败: $fileName");
          }
        } catch (e) {
          if (_useWiFiChannel) {
            await _wifiManager.reconnect(); // 实现重连逻辑
            i--; // 重试当前文件
          }
        }
      }
      
      // 上传完成后排序录音列表
      RecordingService().recordings.sort((a, b) {
        try {
          DateTime dateA = DateFormat('yyyy-MM-dd HH:mm:ss').parse(a['createdAt']);
          DateTime dateB = DateFormat('yyyy-MM-dd HH:mm:ss').parse(b['createdAt']);
          return dateA.compareTo(dateB);
        } catch (e) {
          print("日期解析错误: $e, 使用默认排序");
          return 0; // 保持原顺序
        }
      });
      
      globalAutoUpload = false;
      // 所有文件传输完成
      UploadManager().complete();
      
      // 延迟2秒后重置状态
      Future.delayed(const Duration(seconds: 2), () {
        UploadManager().reset();
      });
    
      print("所有文件上传完成，录音信息已按创建时间排序");
    } catch (e) {
      print("文件上传失败To: $e");
    } finally {
      
      if (_useWiFiChannel) {
        await _wifiManager.disconnect();
        deviceWifiExit();
        _useWiFiChannel = false;
        wifiChannelNotifier.value = false;
      }
      _transferStopwatch.stop();
      if (_abortUpload) {
        uploadManager.reset(); // 中断时完全重置
      }
    }
  }
  
  
  //将字节数组转换为十六进制ASCII表示形式
  //输入的字节数组，如 [0x04, 0x53, 0x62]
  //返回转换后的ASCII字节数组，每个字节用两个ASCII字符表示，中间用空格分隔
  //如上输入后得到的输出：[0x30, 0x34, 0x20, 0x35, 0x33, 0x20, 0x36, 0x32]
  List<int> convertToHexAscii(List<int> byteArray) {
    List<int> result = [];
    
    for (int i = 0; i < byteArray.length; i++) {
      if (i > 0) {
        result.add(0x20); // 添加空格分隔符
      }
      
      // 将字节转换为两个十六进制字符的ASCII码
      int highNibble = (byteArray[i] >> 4) & 0x0F;
      int lowNibble = byteArray[i] & 0x0F;
      
      // 转换为ASCII字符
      result.add(highNibble < 10 ? 0x30 + highNibble : 0x41 + (highNibble - 10));
      result.add(lowNibble < 10 ? 0x30 + lowNibble : 0x41 + (lowNibble - 10));
    }
    
    return result;
  }
  
  
  // 通过wifi命令通道发送
  void deviceWifiExit() async {  
    
    if (_useWiFiChannel && _wifiManager.isConnected) {
      List<int> wifiCmd = [0x46,0x33,0x20,0x00,0x00];  // 关闭设备wifi功能
      // 如果正在使用WiFi通道，通过命令通道发送退出命令
      try {
        await _wifiManager.sendCommand(wifiCmd);
        print("通过WiFi命令通道发送关闭wifi指令: $wifiCmd");
        
        // 等待设备响应
        //await _waitForWiFiResponse(0xf3, Duration(seconds: 5));
      } catch (e) {
        print("通过WiFi发送关闭命令失败: $e");
      }
    } else {
      List<int> wifiCmd = [0xf3, 0x00];  // 关闭设备wifi功能
      // 否则通过蓝牙发送
      await _sendBluetoothCommand(wifiCmd);
    }
    
    globalWifiMode = false;
  }
  
  
  // 在initialize方法中或适当位置添加WiFi命令监听
  //void initializeWiFiCommandListener() {
  //  _wifiCommandSubscription = _wifiManager.commandStream.listen((data) {
  //    // 处理从WiFi命令通道接收到的数据
  //    _handleWiFiCommandData(data);
  //  });
  //}
  
  // 处理WiFi命令数据
  void _handleWiFiCommandData(List<int> data) {
    if (data.isEmpty) return;
    
    print("通过WiFi命令通道接收到数据: ${data.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");
    
    // 检查是否是文件上传相关的命令 (0x04 开头的命令)
    if (data[0] == 0x04 || data[0] == 0x34) {
      print("通过WiFi命令通道接收到文件上传命令，调用uploadFileDealwith");
      uploadFileDealwith(data);
    }
    
    // 同时通知所有反馈监听器（用于waitForUploadCompletion等）
    for (final listener in _feedbackListeners) {
      listener(data);
    }
  }
  
 
  Future<bool> switchToWiFiChannel() async {
    // 取消旧的 WiFi 订阅（如果存在）
    _wifiFileSubscription?.cancel();
    _wifiCommandSubscription?.cancel();
    
    // 建立文件接收监听
    _wifiFileSubscription = _wifiManager.dataStream.listen((data) {
      //print("----通过 WiFi 接收文件数据: ${data.length} byte, data:[$data]s");
      print("----通过WiFi数据通道接收文件数据: ${data.length} bytes.");
      _saveAudioDataFromFile(data);
    }, onError: (error) {
      print("WiFi 文件接收错误: $error");
      return false;
    });
    
    // 建立命令监听
    _wifiCommandSubscription = _wifiManager.commandStream.listen((data) {
      _handleWiFiCommandData(data);
    }, onError: (error) {
      print("WiFi 命令接收错误: $error");
    });
    
    print('通过WiFi命令通道发送切换指令');
    // 通过3006端口发送切换命令
    //List<int> command = [0x0a, 0x01]; // 切换到wifi通道上传
    List<int> command = [0x30,0x61,0x20,0x30,0x31]; // 发送0a 01切换到wifi通道上传
    // 设备端收到：5B 24 5D 5B 53 4B 54 5D 5B 44 41 54 41 5D 5B 31 5D 5B 35 5D 3A 30 61 20 30 31 0D 0A
    // 转换成字符串：[$][SKT][DATA][1][5]:0a 01\r\n 
    try {      
      await _wifiManager.sendCommand(command);
      print("已通过WiFi命令通道发送命令: $command");
        
      // 不再等待蓝牙反馈，直接设置状态
      _useWiFiChannel = true;
      audioRunState = 0;
      wifiChannelNotifier.value = true;
      notifyListeners();
      
      // 通知所有等待中的传输任务切换到WiFi通道
      _notifyChannelSwitch();
        
      return true;
    } catch (e) {
      print("通过WiFi发送命令失败: $e");
      return false;
    }
  }
  
  // 通知通道切换事件
  void _notifyChannelSwitch() {
    // 这里可以添加其他需要响应通道切换的逻辑
    print("通道已切换到WiFi，正在运行的传输任务将自动适配");
  }
  
  // 在初始化蓝牙时添加全局监听
  void initialize() {
    addConnectionListener((connected) {
      if (connected) {
        if(globalTestFlag == false)startGlobalUpload();
      }
    });
    print("---Func initialize");
    startAutoConnectTimer(true); // 在应用启动时启动自动连接定时器
  }
    
  Function(bool, String?, int, int, String?, int)? onRecordingStateChanged;  // 用于回调的函数 

  factory BluetoothManager() {   
    return _instance;  
  }  

  BluetoothManager._internal();  

  // 获取已连接设备  
  DiscoveredDevice? get connectedDevice => _connectedDevice;  

  // 请求必要的权限  
  Future<bool> requestPermissions() async {  
    final locationStatus = await Permission.location.request();  
    final bluetoothConnectStatus = await Permission.bluetoothConnect.request();  
    final bluetoothScanStatus = await Permission.bluetoothScan.request();  

    if (locationStatus.isGranted &&   
        bluetoothConnectStatus.isGranted &&   
        bluetoothScanStatus.isGranted) {  
      return true; // 所有必要权限都被授予  
    } else {  
      return false; // 某些权限未被授予  
    }  
  } 

  // 连接设备并交换 MTU 
  Future<void> connectDevice(DiscoveredDevice device) async {  
    // 如果已经连接其他设备，先断开  
    if (_connectedDevice != null && _connectedDevice!.id != device.id) {  
      await disconnectDevice();  
    }  

    try {  
      // 清理旧连接
      await _connectionSubscription?.cancel();
      _connectionSubscription = null;
      _connectionSubscription = ble.connectToDevice(id: device.id, connectionTimeout: const Duration(seconds: 10), ).listen((connectionState) async {  
        if (connectionState.connectionState == DeviceConnectionState.connected) {  
          await Future.delayed(const Duration(milliseconds: 200)); // 等待连接稳定
          _connectedDevice = device; 
          
          // 发现服务（优先执行）
          try {
            await ble.discoverAllServices(device.id)
                .timeout(const Duration(seconds: 10));  // 设置10秒超时
            print("服务发现成功");
          } on TimeoutException {
            print("服务发现超时，尝试重连...");
            //await ble.discoverAllServices(device.id); // 重试一次
            await disconnectDevice();
            await connectDevice(device); // 触发重连
            return;
          } catch (e) {
            print("服务发现失败: $e");
            await disconnectDevice();
            return;
          }

          // 启动 MTU 交换  
          await _exchangeMtu(device.id);  
          // 订阅特性  
          subscribeToCharacteristics(); 
          
          // 获取已发现的服务  
          final services = await ble.getDiscoveredServices(device.id); 
          // 查找目标服务和特性  
          for (var service in services) {  
            if (service.id == targetServiceUuid) {  
              // 使用 QualifiedCharacteristic 
              final commandCharacteristic = QualifiedCharacteristic(  
                serviceId: targetServiceUuid,  
                characteristicId: commandCharacteristicUuid,  
                deviceId: _connectedDevice!.id,  
              ); 
              
              // 停止自动连接定时器
              stopAutoConnectTimer();
              
              // 发送RTC同步时间指令  
              _sendRTCSyncCommand();
              await Future.delayed(const Duration(milliseconds: 50)); 

              await _loadSettings();
              if(globalRecordMode == "边录音边上传"){
                final modeCommand = [0x0D, 0x10];
                await ble.writeCharacteristicWithoutResponse(  
                  commandCharacteristic,  
                  value: modeCommand,  
                ); 
                print("设置边录音边上传模式.");
              }else{
                final modeCommand = [0x0D, 0x01];
                await ble.writeCharacteristicWithoutResponse(  
                  commandCharacteristic,  
                  value: modeCommand,  
                ); 
                print("设置仅录音模式.");
              }
              await Future.delayed(const Duration(milliseconds: 50));  
      
              // 保存连接设备并发送snid信息
              await _saveConnectedDeviceInfo();   

              //updateConnectionStatus(true); 
              return;  
            }  
          } 
          print("未找到目标服务特性！");
          
        } else if (connectionState.connectionState == DeviceConnectionState.disconnected) {  
          //print("设备 ${device.name} 已断开连接");  
          // 增加延迟处理防止竞争条件
          await Future.delayed(const Duration(milliseconds: 200));
          await disconnectDevice();
        }  
      }, onError: (error) {  
        print("连接错误: ${error.toString()}");
        if (error is BleDisconnectedException) {
          // 安全处理已断开连接的情况
          WidgetsFlutterBinding.ensureInitialized().addPostFrameCallback((_) {
            disconnectDevice();
          });
        }
        
      }); 
      
      _setupConnectionListeners();
       
    } catch (e) {  
      print("连接设备失败: $e"); 
      print("---Func connectDevice catch");
      await disconnectDevice();
      startAutoConnectTimer(false);  // 启动自动连接定时器
    }finally {
    }  
  }  

  // 交换 MTU 值  
  Future<void> _exchangeMtu(String deviceId) async {  
    if (_connectedDevice == null) return;
    const int mtuSize = 517; // 设置 MTU 的目标大小  
    try {  
      // 请求 MTU 交换  
      int mtuResponse = await ble.requestMtu(deviceId: deviceId, mtu: mtuSize); // 在这里确认传递 deviceId 和 mtu  
      print("MTU交换成功，设置MTU为:$mtuResponse");  
    } catch (e) {  
      print("设置MTU失败: $e");
      await disconnectDevice();
    }  
  }  
  
  Future<void> disconnectDevice() async {
    try {
      // 第一步：取消所有订阅
      await _cancelAllSubscriptions();
  
      // 第二步：清理蓝牙库内部状态（关键新增）
      if (_connectedDevice?.id != null) {
        await ble.clearGattCache(_connectedDevice!.id).catchError((e) {
          print("清理GATT缓存失败: $e");
        });
      }
  
      // 第三步：重置状态
      _connectedDevice = null;
      _responseCompleter?.completeError("连接已断开");
      _responseCompleter = null;
  
      // 第四步：关闭文件
      if(_audioFile != null) _audioFilePathTemp = _audioFile!.path;
      await _closeAudioFiles();
  
      // 第五步：更新UI状态
      updateConnectionStatus(false);
      UploadManager().reset();
  
      print("安全断开完成");
    } catch (e) {
      print("断开过程中捕获异常: $e");
    } finally {
      startAutoConnectTimer(false);
    }
  }
  
  
  void _setupConnectionListeners() {
    _connectionSubscription?.onError((error) {
      if (error is BleDisconnectedException) {
        print("底层连接断开: ${error.deviceId}");
        // 延迟处理确保状态同步
        Future.delayed(const Duration(milliseconds: 100), () => disconnectDevice());
      }
    });
  }
  
 
  Future<void> _cancelAllSubscriptions() async {
    // 定义需要取消的订阅列表
    final subscriptions = [
      _connectionSubscription,
      _audioSubscription,
      _feedbackSubscription,
      _feedbackTuneSubscription,
      _fileSubscription,
      _wifiFileSubscription,
      _wifiCommandSubscription,
    ].whereType<StreamSubscription<dynamic>>().toList();
  
    // 使用 Future.wait 并行取消订阅
    await Future.wait(subscriptions.map((sub) async {
      try {
        await sub.cancel().timeout(
          const Duration(milliseconds: 500),
          onTimeout: () {
            print("${sub.runtimeType} 取消超时，强制释放");
            return null;
          },
        );
      } catch (e) {
        print("取消订阅时安全捕获异常: $e");
      }
    }));
  
    // 重置所有订阅引用
    _connectionSubscription = null;
    _audioSubscription = null;
    _feedbackSubscription = null;
    _feedbackTuneSubscription = null;
    _fileSubscription = null;
    _wifiFileSubscription = null;
    _wifiCommandSubscription = null;
  
    print("所有订阅已安全取消");
  }

  
  Future<void> _closeAudioFiles() async {
    try {
      await _audioSink?.flush();  // 异步刷新缓冲区（如果需要）
      _audioSink?.close();
      await _audioSinkFromFile?.flush();  // 异步刷新缓冲区（如果需要）
      _audioSinkFromFile?.close();
    } catch (e) {
      print("关闭文件流时异常: $e");
    } finally {
      _audioFile = null;
      _audioFileFromFile = null;
      _audioSink = null;
      _audioSinkFromFile = null;
    }
  }
  
  
  /// 重置超时计时器  
  void _resetTimeout() {  
    // 如果已有计时器，先取消  
    _timeoutTimer?.cancel();  
  
    // 设置新的计时器  
    _timeoutTimer = Timer(const Duration(milliseconds: 50), () {  
      print("等待超时，拼接数据包");  
      // 超时时，拼接数据并完成  
      _finalizeData();  
    });  
  }  

  /// 拼接数据并完成  
  void _finalizeData() {  
    // 取消超时计时器  
    _timeoutTimer?.cancel();  
    _timeoutTimer = null;  
  
    // 拼接数据包  
    if (_cachedData.isNotEmpty) {  
      _cachedData.insert(0, 0x03); // 插入第一个字节  
      _cachedData.insert(1, _accumulatedSecondByte); // 插入累加的第二个字节  
  
      print("所有数据包接收完毕，拼接后的数据: ${_cachedData.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");  
  
      // 完成响应的 Completer  
      if (_responseCompleter != null && !_responseCompleter!.isCompleted) { 
        print("_finalizeData，_responseCompleter!.complete(_cachedData) done."); 
        _responseCompleter!.complete(_cachedData);  
      } else {  
        print("_finalizeData: _responseCompleter is null or already completed.");  
      }   
    }  
    // 重置状态  
    //_cachedData.clear();  
    _isWaitingForNextPacket = false; 
    
    // 当最后一个数据包处理完成后
    if (_useWiFiChannel && _receivedBytes >= _totalBytes) {
      scheduleMicrotask(() async {
        await _wifiManager.disconnect();
        deviceWifiExit();
        _useWiFiChannel = false;
        wifiChannelNotifier.value = false;
        
        // 释放 WiFi 订阅
        await _wifiFileSubscription?.cancel();
        _wifiFileSubscription = null;
      });
    }
    
  } 
  
  // 订阅蓝牙设备的特性  
  void subscribeToCharacteristics({Function(List<int>)? onAudioReceivedCallback}) async {  
    if (_connectedDevice == null) {  
      print("没有连接的设备，无法订阅特性");  
      return;  
    } 
    // 取消之前的订阅（如果存在）  
    await _cancelSubscriptions();
    
    // 重置订阅状态标记
    _isSubscribingAudio = false; 
    
    // 文件上传订阅
    final fileCharacteristic = QualifiedCharacteristic(  
      serviceId: targetServiceUuid,  
      characteristicId: fileCharacteristicUuid,  
      deviceId: _connectedDevice!.id,  
    );
    _fileSubscription = ble.subscribeToCharacteristic(fileCharacteristic).listen((data) {  
      if (data.isNotEmpty) {  
        //print("接收到文件通道反馈数据: ${data.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");
        if(_useWiFiChannel == false){
          print("---bluetooth接收到文件通道反馈数据: ${data.length} bytes.");
          //print("---bluetooth接收到文件通道反馈数据:  ${data.length} bytes.   ${data.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");
          _saveAudioDataFromFile(data); 
        }
      }  
    }, onError: (error) {  
      print("订阅文件特性出错: $error");  
      }
    );     

    // 订阅反馈特性  
    final feedbackCharacteristic = QualifiedCharacteristic(  
      serviceId: targetServiceUuid,  
      characteristicId: responseCharacteristicUuid,  
      deviceId: _connectedDevice!.id,  
    );  

    _feedbackSubscription = ble.subscribeToCharacteristic(feedbackCharacteristic).listen((data) {  
      if (data.isNotEmpty) {  
        print("接收到反馈数据: ${data.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");  
    
        // 检查是否需要拼接数据包  
        if (data.length >= 2 && data[0] == 0x03) {  
          if (data[1] == 0x0d) {    // 当前数据包后续可能还有包
            // 如果这是第一个数据包，初始化累加和缓存  
            if (!_isWaitingForNextPacket) {  
              _cachedData.clear();  
              _accumulatedSecondByte = data[1]; // 初始化累加值  
              _isWaitingForNextPacket = true; // 标记为正在等待后续数据包  
            } else {  
              // 如果是后续数据包，累加第二个字节  
              _accumulatedSecondByte += data[1];  
            }  
            // 缓存当前数据包（去掉前两个字节后拼接）  
            _cachedData.addAll(data.sublist(2)); 
    
            // 重置超时计时器  
            _resetTimeout(); 
          } else {  
            // 如果这是第一个数据包 且不需要拼接 (data[0] == 0x03 且 data[1] != 0x0d)  
            if (!_isWaitingForNextPacket) {  
              print("这是第一个数据包且不需要拼接.");
              // 直接处理该数据包  
              _handleFeedback(data); 
              // 完成响应的 Completer  
              if (_responseCompleter != null && !_responseCompleter!.isCompleted) {  
                _responseCompleter!.complete(data);  
              } 
              // 结束处理，不再缓存和等待  
              return;  
            }  
            // 如果是后续的最后一个数据包  
            // 缓存当前数据包（去掉前两个字节后拼接）  
            _accumulatedSecondByte += data[1];  
            _cachedData.addAll(data.sublist(2)); 
    
            // 拼接完成，将第一个数据包的第二个字节替换为累加值 
            _finalizeData();
          }  
        } else {  
          // 如果数据包不是以 0x03 开头，或者格式不符，直接处理它  
          _handleFeedback(data);  
    
          // 完成响应的 Completer  
          if (_responseCompleter != null && !_responseCompleter!.isCompleted) {  
            _responseCompleter!.complete(data);  
          }  
        }  
      }  
    }, onError: (error) {  
      print("订阅反馈特性出错: $error");  
      // 如果发生错误，完成错误的 Completer  
      if (_responseCompleter != null && !_responseCompleter!.isCompleted) {  
        _responseCompleter!.completeError(error);  
      }  
      if (error is BleDisconnectedException) {
        print("蓝牙连接已断开，清理资源...");
        //_cancelSubscriptions();
        _cancelFeedbackSubscriptions();
        updateConnectionStatus(false);
        //startAutoConnectTimer(false);
      }
    });  
    
    
    // 订阅反馈特性  
    final feedbackTuneCharacteristic = QualifiedCharacteristic(  
      serviceId: targetServiceUuid,  
      characteristicId: responseCharacteristicTuneUuid,  
      deviceId: _connectedDevice!.id,  
    );  

    _feedbackTuneSubscription = ble.subscribeToCharacteristic(feedbackTuneCharacteristic).listen((data) {  
      if (data.isNotEmpty) {  
        print("接收到Tune反馈数据: ${data.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}"); 
        _handleFeedbackTune(data); 
        // 完成响应的 Completer  
        if (_responseCompleter != null && !_responseCompleter!.isCompleted) {  
          _responseCompleter!.complete(data);  
        } 
      }  
    }, onError: (error) {  
      print("订阅反馈特性出错: $error");  
      // 如果发生错误，完成错误的 Completer  
      if (_responseCompleter != null && !_responseCompleter!.isCompleted) {  
        _responseCompleter!.completeError(error);  
      }  
      if (error is BleDisconnectedException) {
        print("蓝牙连接已断开，清理资源...");
        //_cancelSubscriptions();
        _cancelFeedbackSubscriptions();
        updateConnectionStatus(false);
        //startAutoConnectTimer(false);
      }
    }); 
    
    
    if (_connectedDevice == null) {
      print("没有连接的设备，无法订阅特性");
      return;
    }
    
    print("尝试订阅音频，当前订阅状态: $_isSubscribingAudio, 订阅实例: $_audioSubscription");
    
    // 使用标记防止重复进入
    if (_isSubscribingAudio) return;
    _isSubscribingAudio = true;

    try {
      // 彻底取消旧订阅
      await _cancelAudioSubscriptions();

      // 订阅音频数据特性
      final audioCharacteristic = QualifiedCharacteristic(
        serviceId: targetServiceUuid,
        characteristicId: audioCharacteristicUuid,
        deviceId: _connectedDevice!.id,
      );
   
      _audioSubscription = ble.subscribeToCharacteristic(audioCharacteristic).handleError((error) async {
        print("音频订阅错误: $error");
        _isSubscribingAudio = false;
        // 错误分类处理
        if (error is BleDisconnectedException) {
          print("操作超时，延迟重试...");
          await Future.delayed(const Duration(seconds: 2));
        }
        // 检查设备是否仍然连接
        if (_connectedDevice != null && !_isSubscribingAudio) {
          print("尝试重新订阅音频特性...");
          subscribeToCharacteristics(onAudioReceivedCallback: onAudioReceivedCallback);
        }
      }).listen((data) async {
        if (data.isNotEmpty) {
          try {
            // 异步处理数据
            await _processAudioData(data, onAudioReceivedCallback);
          } catch (e) {
            print("音频数据处理异常: $e");
          }
        }
      });
      print("成功订阅音频数据更新"); 
    } catch (e) {
      print("订阅音频特性时发生严重错误: $e");
      _isSubscribingAudio = false;
      _cancelAudioSubscriptions();
    } finally {
      _isSubscribingAudio = false;
    } 
           
  }  
  
  // 新增方法：处理音频数据
  Future<void> _processAudioData( List<int> data, Function(List<int>)? onAudioReceivedCallback, ) async {
    try {
      _saveAudioData(data);
      if (onAudioReceivedCallback != null && CallbackValid == 1) {
        onAudioReceivedCallback(data);
      }
    } catch (e) {
      print("音频回调处理异常: $e");
    }
  }

  Future<void> _cancelAudioSubscriptions() async {
    if (_audioSubscription == null) return;
  
    try {
      final localSub = _audioSubscription;
      _audioSubscription = null;
      
      await localSub?.cancel().timeout(
        const Duration(milliseconds: 500),
        onTimeout: () {
          print("音频订阅取消超时，强制终止");
          localSub.onData(null);
          return Future.value();
        }
      );
    } catch (e) {
      print("取消音频订阅时安全捕获异常: $e");
    }
  }
  
  
  // 修改取消订阅逻辑，完全兼容物理连接中断场景
  Future<void> _cancelFileSubscriptions() async {    
    try {
      print("[SAFE-CANCEL] 启动安全取消流程");
      if (_fileSubscription != null) {
        // 记录当前订阅实例防止空指针
        final localSub = _fileSubscription;
        _fileSubscription = null; // 立即解除全局引用
  
        // 安全取消模式
        try {
          print("[SAFE-CANCEL] 尝试优雅取消");
          await localSub?.cancel().catchError((e) {
            print("[SAFE-CANCEL] 取消过程中捕获可忽略异常: ${e.toString()}");
          }).timeout(const Duration(milliseconds: 500), onTimeout: () {
            print("[SAFE-CANCEL] 取消超时，强制终止");
            return Future.value(); // 返回空Future防止异常
          });
        } finally {
          // 确保资源释放
          localSub?.onData(null); // 中断数据流
        }
      }
    } catch (e) {
      print("[SAFE-CANCEL] 安全取消捕获顶层异常: ${e.toString()}");
    } finally {
      print("[SAFE-CANCEL] 音频订阅资源最终清理完成");
    }
  }


  Future<void> _cancelFeedbackSubscriptions() async {
    
    try {
      print("[SAFE-CANCEL] 启动安全取消流程");
      if (_feedbackSubscription != null) {
        // 记录当前订阅实例防止空指针
        final localSub = _feedbackSubscription;
        _feedbackSubscription = null; // 立即解除全局引用
  
        // 安全取消模式
        try {
          print("[SAFE-CANCEL] 尝试优雅取消");
          await localSub?.cancel().catchError((e) {
            print("[SAFE-CANCEL] 取消过程中捕获可忽略异常: ${e.toString()}");
          }).timeout(const Duration(milliseconds: 500), onTimeout: () {
            print("[SAFE-CANCEL] 取消超时，强制终止");
            return Future.value(); // 返回空Future防止异常
          });
        } finally {
          // 确保资源释放
          localSub?.onData(null); // 中断数据流
        }
      }
    } catch (e) {
      print("[SAFE-CANCEL] 安全取消捕获顶层异常: ${e.toString()}");
    } finally {
      print("[SAFE-CANCEL] 反馈订阅资源最终清理完成");
    }
  }


  Future<void> _cancelSubscriptions() async{
    // 取消音频订阅
    await _cancelAudioSubscriptions();
    // 取消反馈订阅
    await _cancelFeedbackSubscriptions();
    // 取消文件订阅
    await _cancelFileSubscriptions();
    
  }
    
  // 通用命令发送方法  
  Future<SendCommandResult> sendCommand(List<int> command) async {  
    if (_connectedDevice == null) {  
      print("没有连接设备，无法发送命令");  
      //return null; 
      return SendCommandResult(status: CommandStatus.noConnection); // 返回 noConnection 状态 
    }  
  
    final commandCharacteristic = QualifiedCharacteristic(  
      serviceId: targetServiceUuid,  
      characteristicId: commandCharacteristicUuid,  
      deviceId: _connectedDevice!.id,  
    ); 
    
    if(audioRunState == 1){
      if(command[0] == 0x04){
        return SendCommandResult(status: CommandStatus.recording); 
      }
    }else if(audioRunState == 2){
      if(command[0] == 0x01){
        return SendCommandResult(status: CommandStatus.uploading); 
      }
    }
    
    try {  
      // 创建 Completer 用于同步等待响应  
      _responseCompleter = Completer<List<int>>();
      // 写入命令到设备  
      await ble.writeCharacteristicWithoutResponse(  
        commandCharacteristic,  
        value: command,  
      );  
      print("已发送命令: ${command.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");   
  
      // 等待设备的响应  
      final response = await _responseCompleter!.future.timeout(  
        const Duration(seconds: 15),  
        onTimeout: () {  
          print("sendCommand等待响应超时");  
          return []; 
        },  
      );       
      //return response.isNotEmpty ? response : null; // 如果响应为空，则返回 null 
      if (response.isNotEmpty) {  
        print("sendCommand response is: $response."); 
        return SendCommandResult(response: response, status: CommandStatus.success); // 返回成功响应  
      } else {  
        print("sendCommand response is Empty."); 
        return SendCommandResult(status: CommandStatus.emptyResponse); // 返回响应为空的状态  
      } 
    } catch (e) {  
      print("发送命令时出错: $e");  
      //return null;  
      return SendCommandResult(status: CommandStatus.sendError); // 发送命令出错 
    } finally {
      // 确保 Completer 在方法结束时被正确重置  
      if (_responseCompleter != null && !_responseCompleter!.isCompleted) {  
        print("sendCommand: Cleaning up incomplete _responseCompleter.");  
        _responseCompleter!.complete([]);  
      }   
      _responseCompleter = null; // 将 Completer 重置为 null  
    } 
  } 
  
  
  // 调测命令发送方法  
  Future<SendCommandResult> sendCommandTune(List<int> command) async {  
    if (_connectedDevice == null) {  
      print("没有连接设备，无法发送命令");  
      //return null; 
      return SendCommandResult(status: CommandStatus.noConnection); // 返回 noConnection 状态 
    }  
  
    final commandCharacteristic = QualifiedCharacteristic(  
      serviceId: targetServiceUuid,  
      characteristicId: commandCharacteristicTuneUuid,  
      deviceId: _connectedDevice!.id,  
    ); 
           
    try {  
      // 创建 Completer 用于同步等待响应  
      _responseCompleter = Completer<List<int>>();
      // 写入命令到设备  
      await ble.writeCharacteristicWithoutResponse(  
        commandCharacteristic,  
        value: command,  
      );  
      print("已发送命令: ${command.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");   
  
      // 等待设备的响应  
      final response = await _responseCompleter!.future.timeout(  
        const Duration(seconds: 5),  
        onTimeout: () {  
          print("sendCommand等待响应超时");  
          return []; 
        },  
      );       
      //return response.isNotEmpty ? response : null; // 如果响应为空，则返回 null 
      if (response.isNotEmpty) {  
        print("sendCommand response is: $response."); 
        return SendCommandResult(response: response, status: CommandStatus.success); // 返回成功响应  
      } else {  
        print("sendCommand response is Empty."); 
        return SendCommandResult(status: CommandStatus.emptyResponse); // 返回响应为空的状态  
      } 
    } catch (e) {  
      print("发送命令时出错: $e");  
      //return null;  
      return SendCommandResult(status: CommandStatus.sendError); // 发送命令出错 
    } finally {
      // 确保 Completer 在方法结束时被正确重置  
      if (_responseCompleter != null && !_responseCompleter!.isCompleted) {  
        print("sendCommand: Cleaning up incomplete _responseCompleter.");  
        _responseCompleter!.complete([]);  
      }   
      _responseCompleter = null; // 将 Completer 重置为 null  
    } 
  }

    
  // 发送RTC同步时间指令  
  Future<void> _sendRTCSyncCommand() async {  
    // 获取当前系统时间  
    DateTime syncTime = DateTime.now();  
    // 将当前时间转换为时间戳（单位：秒）  
    int timestamp = syncTime.millisecondsSinceEpoch ~/ 1000;
    // 转换时间戳为字节数组  
    List<int> command = _buildRTCSyncCommand(timestamp); 
    // 发送指令到蓝牙设备  
    try {  
      await sendCommand(command); 
      print("已发送RTC同步时间指令: ${command.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}");  
    } catch (e) {  
      print("发送RTC同步时间指令时出错: $e");  
    }  
  }  

  // 构建RTC同步指令的字节数组  
  List<int> _buildRTCSyncCommand(int timestamp) {  
    // 将时间戳转换为字节数组  
    List<int> timestampBytes = [  
      (timestamp >> 24) & 0xFF, // 高字节  
      (timestamp >> 16) & 0xFF,  
      (timestamp >> 8) & 0xFF,  
      timestamp & 0xFF, // 低字节  
    ];  
    // 构建最终的指令  
    return [0xe5] + timestampBytes; // 组合指令和时间戳字节  
  }  

  // 处理反馈数据  
  void _handleFeedback(List<int> data) async {  
    if (data[0] == 0x01) { // 录音启动反馈  
      if (data[1] == 0x01) {  
        print("录音启动成功，录音模式globalRecordMode ：$globalRecordMode."); 
        if(globalRecordMode != "仅录音" || globalRealRecMode ){
          print("录音文件初始化");
          _initializeAudioFile(''); // 打开文件准备写入音频数据
        }
        audioRunState = 1;
        if (onRecordingStateChanged != null) {  
          onRecordingStateChanged!(true, null, 0x01, fileindex, null, CallbackValid); // 通知主页面录音已开始  
        }  
      } else {  
        audioRunState = 0; 
        if(data[2] == 0x01){
          print("设备正在录音.");
          if (onRecordingStateChanged != null) {  
            onRecordingStateChanged!(true, null, 0x08, fileindex, null, CallbackValid); // 通知主页面设备正在录音  
          }
        }else{
          print("录音启动失败."); 
        }
      }  
    }else if (data[0] == 0x02 && data[1] == 0x00) { // 录音停止反馈  
      if (data[2] == 0x01) {  
        print("录音停止成功");  
        String? filePath = "";
        if(globalRecordMode != "仅录音" || globalRealRecMode){
          filePath = _audioFile?.path;  // 获取文件路径  
          _closeAudioFile(); // 停止写入并关闭文件流 
        }
        audioRunState = 0;
        fileindex = data[3];
        //String uploadFile = data.sublist(4).map((byte) => String.fromCharCode(byte)).join(''); 
        String uploadFile = data.sublist(5).map((byte) => String.fromCharCode(byte)).join('');  
        print("录音停止，fileindex: $fileindex, _uploadFilename：$uploadFile "); 
        if (onRecordingStateChanged != null) { 
          onRecordingStateChanged!(false, filePath, 0x02, fileindex, uploadFile, CallbackValid); // 通知主页面录音已停止  
        }
      }else if(data[2] == 0x02){ 
        print("录音文件为空");  
        String? filePath = "";
        if(globalRecordMode != "仅录音" || globalRealRecMode){
          filePath = _audioFile?.path;  // 获取文件路径 
          _closeAudioFile(); // 停止写入并关闭文件流 
        }
        audioRunState = 0;
        //String uploadFile = 'nofile';  
        if (onRecordingStateChanged != null) { 
          onRecordingStateChanged!(false, filePath, 0x02, fileindex, 'nofile', CallbackValid); // 通知主页面录音已停止  
        }
        
      }else {  
        print("录音停止失败");  
      }  
    }else if (data[0] == 0xe1) {  // 电量反馈
      print("设备当前电量：${data[1]}%");
    }else if (data[0] == 0xe3) { 
      // 获取版本号（将后续的 12 字节转换为字符串）  
      String version = data.sublist(1).map((byte) => String.fromCharCode(byte)).join('');  
      print("设备版本号: $version");  
      
    }else if (data[0] == 0x04) { 
      uploadFileDealwith(data);
     
    }else if (data[0] == 0xF4) {
      print("接收到wifi信息: $data"); 
      getWifiSsid(data);
      print("接收到wifi ssid: $globalWifiSsid"); 
    }else {  
      print("未知反馈: $data");  
    }  
  }  
  
  
  // 处理Tune反馈数据  
  void _handleFeedbackTune(List<int> data) async {  
    if (data[0] == 0x1B && data[1] == 0x1B) { // 录音启动反馈  
      if (data[2] == 0x01) {  
        print("写入新板标志成功");
      } else {  
        print("写入新板标志失败");
      }  
    }if (data[0] == 0x13) { // 录音启动反馈  
      if (data[2] == 0x01) {  
        print("天线切换成功");
      } else {  
        print("天线切换失败");
      }  
    }else {  
      print("未知反馈: $data");  
    }  
  } 
  
  
  void getWifiSsid(List<int> responseBytes) {  
    // ssid:test_8711:ver:V1.1
    // 接收到反馈数据: f4 30 73 73 69 64 3a 74 65 73 74 5f 38 37 31 31 3a 76 65 72 3a 56 31 2e 31 00
    // 去掉命令头和长度字段，假设从索引2开始是有效字符串数据  
    final dataBytes = responseBytes.sublist(2);  
  
    // 把字节转换为UTF8字符串，注意遇到0x00为字符串结束符  
    final decodedString = String.fromCharCodes(  
      dataBytes.takeWhile((byte) => byte != 0).toList(),  
    );  
  
    print('完整消息字符串: $decodedString');  
    // decodedString => "ssid:test_8711:ver:V1.1"  
  
    // 查找 "ssid:" 和 ":ver" 的索引  
    const ssidLabel = 'ssid:';  
    const verLabel = ':ver';  
  
    final ssidStartIndex = decodedString.indexOf(ssidLabel);  
    final verIndex = decodedString.indexOf(verLabel);  
    
    if (ssidStartIndex != -1 && verIndex != -1 && verIndex > ssidStartIndex) {  
      // 计算起始位置（“ssid:” 后面第一个字符位置）  
      final start = ssidStartIndex + ssidLabel.length;  
      globalWifiSsid = decodedString.substring(start, verIndex);  
    } else {  
      print('解析失败，未能找到ssid或ver字段');  
    }  
    print('解析出的SSID: $globalWifiSsid');  
  }
  
  
  void uploadFileDealwith(List<int> data){
    if (data[1] == 0x01 || data[1] == 0x31) {  
      //print("录音文件上传开始"); 
      _initializeAudioFileFromFile(uploadFilename); // 打开文件准备写入音频数据
      print("录音文件上传开始"); 
      audioRunState = 2; 
    } else if (data[1] == 0x00 || data[1] == 0x30){  
      print("录音上传失败"); 
      audioRunState = 0; 
    } else if (data[1] == 0x02 || data[1] == 0x32){  
      print("录音上传结束"); 
      audioRunState = 0; 
      //String? filePath = _audioFileFromFile?.path;  // 获取文件路径 
      _closeAudioFileFromFile(); // 停止写入并关闭文件流 
      // 通知所有监听器  
      for (final listener in _feedbackListeners) {  
        listener(data);  
      }  
    }
  }
  
  
  void OtaDealwith(List<int> data){
    if (data[0] == 0xe6 && data[1] == 0x01 && data[2] == 0x01) {  
      // 通知所有监听器  
      for (final listener in _feedbackListeners) {  
        print("OTA反馈,通知所有监听器");
        listener(data);  
      }  
    }
  }

  // 初始化录音音频文件  
  void _initializeAudioFile(String filename) async {  
    // final directory = Directory('/storage/emulated/0/Download/'); 
    // 获取外部存储目录
    final directory = await getExternalStorageDirectory();
    final aimicDirectory = Directory('${directory!.parent.path}/pcm'); 
    if (!aimicDirectory.existsSync()) {  
      aimicDirectory.createSync(recursive: true);  
    }  
    DateTime now = DateTime.now(); 
    // 格式化文件名称为 audio_YYYYMMDD_HHMMSS.pcm , 
    // storage/emulated/0/Android/data/com.example.aimic/wav/audio_20241107_103048.wav
    if(filename.isNotEmpty){
      _audioFile = File('${aimicDirectory.path}/$filename');
    }else{
      _audioFile = File('${aimicDirectory.path}/audio_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'  
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}.asr');  
    }
    _audioSink = _audioFile!.openWrite(); // 打开文件流  
    print("音频文件已打开: ${_audioFile!.path}");  
    if(CallbackValid == 1){
      RecordingService().startRecording(now, false,_audioFile!.path);
    }
  }
  
  // 初始化上传音频文件  
  void _initializeAudioFileFromFile(String filename) async {  
    // final directory = Directory('/storage/emulated/0/Download/'); 
    // 获取外部存储目录
    final directory = await getExternalStorageDirectory();
    final aimicDirectory = Directory('${directory!.parent.path}/pcm'); 
    if (!aimicDirectory.existsSync()) {  
      aimicDirectory.createSync(recursive: true);  
    }  
    DateTime now = DateTime.now(); 
    // 格式化文件名称为 audio_YYYYMMDD_HHMMSS.pcm , 
    // storage/emulated/0/Android/data/com.example.aimic/wav/audio_20241107_103048.wav
    if(filename.isNotEmpty){
      _audioFileFromFile = File('${aimicDirectory.path}/$filename');
    }else{
      _audioFileFromFile = File('${aimicDirectory.path}/audio_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'  
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}.asr');  
    }
    _audioSinkFromFile = _audioFileFromFile!.openWrite(); // 打开文件流  
    print("音频文件已打开: ${_audioFileFromFile!.path}");  
    
  }

  // 保存录音音频数据  
  Future<void> _saveAudioData(List<int> data) async {  
    if (_audioSink != null) {  
      _audioSink!.add(data); // 将数据写入文件流  
     
    } else {  
      print("音频文件未打开，无法写入数据");  
    }  
  } 
  
  // 保存上传的音频文件数据  
  Future<void> _saveAudioDataFromFile(List<int> data) async {  
    if (_audioSinkFromFile != null) {  
      _audioSinkFromFile!.add(data); // 将数据写入文件流  
      //print("音频数据已写入文件: ${data.length} bytes"); 
            
      _receivedBytes += data.length;  // 累加接收字节数
      // 计算实时传输速度
      final elapsedSeconds = _transferStopwatch.elapsed.inSeconds;  
      final speed = elapsedSeconds > 0 ? _receivedBytes / elapsedSeconds : 0.0;
      // 更新全局进度
      UploadManager().updateState(
        progress: _receivedBytes / _totalBytes,
        speed: _formatSpeed(speed),
      );
    } else {  
      print("上传的音频文件未打开，无法写入数据");  
    }  
  } 
  
  String _formatSpeed(double bytesPerSecond) {
    if (bytesPerSecond > 1048576) {
      return '${(bytesPerSecond / 1048576).toStringAsFixed(1)} MB/s';
    }
    return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
  }
  
  // 关闭录音音频文件  
  void _closeAudioFile() {  
    _audioSink?.close();  
    _audioSink = null;  
    _audioFile = null;  
    print("录音音频文件已关闭");  
  }
  
  // 关闭上传音频文件  
  void _closeAudioFileFromFile() {  
    _audioSinkFromFile?.close();  
    _audioSinkFromFile = null;  
    _audioFileFromFile = null;  
    print("上传音频文件已关闭");  
  }
  
  Future<SendCommandResult> uploadFile(int fileIndex) async {
    final command = [0x04, fileIndex]; // 假设命令 0x04 用于上传文件
    return await sendCommand(command);
  }
  
  Future<SendCommandResult> deleteFile(int fileIndex) async {
    final command = [0x05, fileIndex]; // 假设命令 0x05 用于删除文件
    return await sendCommand(command);
  }
  
}

