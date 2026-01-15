import 'package:flutter/material.dart';  
import 'package:flutter_sound/flutter_sound.dart';  
import 'package:path_provider/path_provider.dart';  
import 'dart:io';  
import 'package:permission_handler/permission_handler.dart';  
import 'package:flutter_background/flutter_background.dart';  
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart'; 
import 'chat_screen.dart';  
import 'search_screen.dart';  
import 'profile_screen.dart';  
import 'home_screen.dart';  
import 'audio_file_manager.dart';  
import 'dart:async'; // 用于 StreamSubscription
import 'BluetoothManager.dart';
import 'SendCommandResult.dart';
import 'realrecord_screen.dart';  
import 'recording_service.dart'; 
import 'globals.dart';
import 'recording_dialog.dart'; 
import 'search_page_main.dart';
import 'device_info_screen.dart';
import 'package:flutter/cupertino.dart';
import 'user_detail_screen.dart'; 

import 'package:tencentcloud_cos_sdk_plugin/cos.dart';
import 'package:tencentcloud_cos_sdk_plugin/pigeon.dart';


final GlobalKey<MyHomePageState> homePageKey = GlobalKey<MyHomePageState>();
// 使用 ValueNotifier 管理全局编辑状态
final ValueNotifier<bool> globalHomeScreenEditNotifier = ValueNotifier(false);


void main() {  
  WidgetsFlutterBinding.ensureInitialized(); // 添加此行
  
  try {  
    runApp(const MyApp());  
    BluetoothManager().initialize(); // 初始化全局蓝牙监听  
  } catch (error) {  
    handleError(error);  
  }  
}


class UndeliverableException implements Exception {  
  final String message;  
  UndeliverableException(this.message);  
}  

class BleDisconnectedException extends UndeliverableException {  
  final String deviceId;  
  final int status;  

  BleDisconnectedException(this.deviceId, this.status)  
      : super('蓝牙连接断开: $deviceId, 状态: $status');  
}

void handleError(Object error) {  
  if (error is BleDisconnectedException) {  
    print("蓝牙连接断开: ${error.deviceId}, 状态: ${error.status}");  
  } else if (error is UndeliverableException) {  
    print("未传递的异常: ${error.message}");  
  } else {  
    print("未知错误: $error");  
  }  
}  

class MyApp extends StatelessWidget {  
  //static int g_AppFlag = 0;  
  const MyApp({super.key});  

  @override  
  Widget build(BuildContext context) {  
    return MaterialApp(  
      title: 'AI MIC',  
      //theme: ThemeData(  
      //  colorScheme: ColorScheme.fromSeed(seedColor: const Color.fromARGB(255, 47, 96, 136)),  
      //  useMaterial3: true,  
      //), 

      theme: ThemeData(  
        // 修改颜色方案  
        colorScheme: ColorScheme.fromSeed(  
          seedColor: const Color.fromARGB(255, 74, 74, 205),  
          primary: const Color.fromARGB(255, 64, 144, 179),  
          secondary: Colors.amber,  
        ),
        useMaterial3: true, // 启用 Material 3 主题
        // 自定义默认文本样式  
        textTheme: const TextTheme(  
          displayLarge: TextStyle(fontSize: 32.0, fontWeight: FontWeight.bold, color: Colors.black), // 用于大型标题  
          bodyLarge: TextStyle(fontSize: 14.0, color: Colors.black87), // 用于较大文本  
          bodyMedium: TextStyle(fontSize: 12.0, color: Colors.black54), // 用于中等文本  
        ), 

        // 自定义按钮主题  
        buttonTheme: const ButtonThemeData(  
          buttonColor: Colors.green, // 按钮颜色  
          textTheme: ButtonTextTheme.primary, // 文本样式  
        ),  

        // 控制其他 UI 元素的默认外观  
        scaffoldBackgroundColor: const Color.fromARGB(255, 225, 225, 225), // 背景色  
      ), 

      home: MyHomePage(key: homePageKey, title: 'AI MIC'), // 您的标题,绑定 GlobalKey  
      //home: const MyHomePage(title: 'AI MIC'), // 绑定 GlobalKey 
    );  
  }  
}  


class MyHomePage extends StatefulWidget {  
  const MyHomePage({super.key, required this.title});  
  final String title;  

  @override  
  State<MyHomePage> createState() => MyHomePageState(); 
} 

class MyHomePageState extends State<MyHomePage> with TickerProviderStateMixin{  
  bool _isRecording = false; // 录音状态  
  final BluetoothManager _bluetoothManager = BluetoothManager(); // 单例的蓝牙管理器
  FlutterSoundRecorder? _recorder;  
  String? _filePath;  
  final AudioFileManager audioFileManager = AudioFileManager(); 
  bool _isSnackbarVisible = false; // 用于跟踪对话框是否可见
  //int _fileindex = 0;
  int selectedIndex = 0; // 用于跟踪当前选中的按钮索引，默认选中第一个按钮
  
  late AnimationController _rotationController;
  
  bool get isBluetoothConnected => _bluetoothManager.getBluetoothConnectStatus();
  
  String getCurrentTimeString() {  
    DateTime now = DateTime.now();  
    return '${now.hour.toString().padLeft(2, '0')}' // 小时  
         '${now.minute.toString().padLeft(2, '0')}' // 分钟  
         '${now.second.toString().padLeft(2, '0')}'; // 秒  
  }

  // 当前连接的蓝牙设备  
  DiscoveredDevice? connectedDevice;
  
  // 定义 GlobalKey 用于管理 HomeScreen 的状态  
  final GlobalKey<HomeScreenState> _homeScreenKey = GlobalKey<HomeScreenState>(); 
  final GlobalKey<SearchScreenState> _SearchScreenKey = GlobalKey<SearchScreenState>(); 

  List<Widget> get _pages => [  
        HomeScreen(key: _homeScreenKey, ), 
        SearchScreen(key: _SearchScreenKey),  
        const ChatScreen(),  
        const ProfileScreen(),  
  ];  
  
  
  void _showRecordingAlertDialog() {  
    showDialog(  
      context: context,  
      builder: (BuildContext context) {  
        return AlertDialog(  
          title: const Text("设备正在录音"),  
          content: const Text("是否要停止录音？"),  
          actions: [  
            TextButton(  
              child: const Text("取消"),  
              onPressed: () {  
                // 选择 "取消"，关闭对话框  
                Navigator.of(context).pop();  
              },  
            ),  
            TextButton(  
              child: const Text("确定"),  
              onPressed: () async {  
                // 选择 "确定"，关闭对话框  
                Navigator.of(context).pop();  
  
                // 发送停止录音命令  
                final command = [0x02, 0x00];  
                final SendCommandResult response =  
                    await _bluetoothManager.sendCommand(command);  
  
                // 如果需要在 UI 中处理返回的结果，可以更新逻辑  
                if (response.status == CommandStatus.success) {  
                  _showSnackbar('已停止录音.');  
                } else {  
                  _showSnackbar('停止录音失败，请重试.');  
                }  
              },  
            ),  
          ],  
        );  
      },  
    );  
  }  
  
  
  Future<List<int>> _sendBluetoothCommand(List<int> command) async {  
    // 调用蓝牙管理器发送命令并接收返回值  
    final SendCommandResult response = await _bluetoothManager.sendCommand(command); 
    await response.ShowCommandFeedback(context, response);

    // 检查 response 是否为 null  
    if (response.status == CommandStatus.success) {
      return response.response ?? []; // 如果 response 为 null，返回空列表 
    } else {  
      return []; 
    }  
  }


  void _handleBluetoothManagerCallback(bool isRecording, String? filePath, int cmd, int devfileindex, String? devfilePath, int realrecFlag) async {  
    //setState(() {  
      //_fileindex = devfileindex;
      if (cmd == 0x01 && realrecFlag == 0) {
        _isRecording = isRecording; // 更新录音状态 
        if(_isRecording ){
          if(_bluetoothManager.getBluetoothConnectStatus() == true){
            DateTime now = DateTime.now();
            RecordingService().startRecording(now, true,'');
          }
          
        }
        
      } else if (cmd == 0x02) {
        _isRecording = isRecording; // 更新录音状态 
        if (!_isRecording && (globalRecordMode != "仅录音" || globalRealRecMode) && filePath != "") {  
          _filePath = filePath; // 更新音频文件路径  
          //_saveRecordingInfo(); 
          //_currentIndex = 0; // 确保导航到首页
        } 
        print("stopRecording and save appfilePath[$filePath] , devfilePath[$devfilePath]");
        if(realrecFlag == 1){
          await RecordingService().stopRecording(false, filePath, devfilePath, true);
        }else{
          await RecordingService().stopRecording(false, filePath, devfilePath, false);
          if(globalRecordDialog == true){
            Navigator.of(context).pop();
          }
        }
        _onTabTapped(0);  // 刷新homescreen页面
        if(realrecFlag == 0 && devfilePath != 'nofile'){ 
          _bluetoothManager.startGlobalUpload();  // 录音结束自动上传
        }
        
      } else if (cmd == 0x04) {  
        if (isRecording) {  
          //_showSnackbar('已开始上传，请稍候...');   
        } else {  
          _filePath = filePath; // 更新音频文件路径  
          //_saveRecordingInfo();   
          //_showSnackbar('设备录音上传完毕.');   
        }  
        
      } else if (cmd == 0x08) {
        //_showSnackbar('设备正在录音.');
        _showRecordingAlertDialog(); 
        
      } else if (cmd == 0x03) {
        _isRecording = isRecording; // 更新录音状态 
        print("Stop recording not normal.");
        if(realrecFlag == 1){
          await RecordingService().stopRecording(false, filePath, devfilePath, true);
        }else{
          await RecordingService().stopRecording(false, filePath, devfilePath, false);
          if(globalRecordDialog == true){
            Navigator.of(context).pop();
          }
        }
        _onTabTapped(0);  // 刷新homescreen页面
        
      }else {  
        
      }  
    setState(() {});  
  }  

  @override  
  void initState() {  
    super.initState(); 
    // 监听 globalHomeScreenEditNotifier 的变化
    globalHomeScreenEditNotifier.addListener(_onEditStateChanged);
    
    _bluetoothManager.onRecordingStateChanged = (isRecording, filePath, cmd, devfileindex, devfilePath, realrecFlag) {  
      _handleBluetoothManagerCallback(isRecording, filePath, cmd, devfileindex, devfilePath, realrecFlag);  
    }; 
    _recorder = FlutterSoundRecorder(); 
    _initializePermissions();
    _recorder!.openRecorder(); 
    //_loadSettings(); // 调用加载设置的方法
    _mainloadConfigurations();
    
    _rotationController = AnimationController(
      duration: const Duration(seconds: 8),
      vsync: this,
    );//..repeat();
    // 初始化时尝试自动连接
    //WidgetsBinding.instance.addPostFrameCallback((_) {
    //  BluetoothManager().tryAutoConnect();
    //});
    
    uploadFileToCosInit();  // 上传文件到腾讯对象存储cos初始化
  
  }  
  
  Future<void> uploadFileToCosInit() async {
  
    String secretId = "AKID0sY0EH6i6JK9lFXcZIqBJDuPgkbEftuj"; //永久密钥 secretId
    String secretKey = "fBTXN1SfeR1NVRBl7GH5fGeqpa7SaaNw"; //永久密钥 secretKey
  
    Cos().initWithPlainSecret(secretId, secretKey);
  
    // 存储桶所在地域简称，例如广州地区是 ap-guangzhou
    String region = "ap-guangzhou";
    // 创建 CosXmlServiceConfig 对象，根据需要修改默认的配置参数
    CosXmlServiceConfig serviceConfig = CosXmlServiceConfig(
        region: region,
        isDebuggable: true,
        isHttps: true,
    );
    // 注册默认 COS Service
    Cos().registerDefaultService(serviceConfig);
    print("uploadFileToCos Init registerDefaultService ok.");
    
    // 创建 TransferConfig 对象，根据需要修改默认的配置参数
    // TransferConfig 可以设置智能分块阈值 默认对大于或等于2M的文件自动进行分块上传，可以通过如下代码修改分块阈值
    TransferConfig transferConfig = TransferConfig(
        forceSimpleUpload: false,
        enableVerification: true,
        divisionForUpload: 2097152, // 设置大于等于 2M 的文件进行分块上传
        sliceSizeForUpload: 1048576, //设置默认分块大小为 1M
    );
    // 注册默认 COS TransferManger
    Cos().registerDefaultTransferManger(serviceConfig, transferConfig);
    print("uploadFileToCos Init registerDefaultTransferManger ok.");
    
    // 也可以通过 registerService 和 registerTransferManger 注册其他实例，用于后续调用
    // 一般用 region 作为注册的key
    //String newRegion = "NEW_COS_REGION";
    //Cos().registerService(newRegion, serviceConfig..region = newRegion);
    //Cos().registerTransferManger(newRegion, serviceConfig..region = newRegion, transferConfig);
  }
  
  
  Future<void> _mainloadConfigurations() async {     
    final directory = await getExternalStorageDirectory();  
    late File configFile = File('${directory!.parent.path}/drawer.ini'); 
    Map<String, String> configurations = {}; // 存储配置项的键值对 
    if (await configFile.exists()) {  
      try {  
        final lines = await configFile.readAsLines();  
        setState(() {  
          for (var line in lines) {  
            final parts = line.split('=');  
            if (parts.length == 2) {  
              configurations[parts[0].trim()] = parts[1].trim();  
            }  
          }  
        });  
      } catch (e) {  
        print('Error reading configuration file drawer.ini: $e');  
      }  
    } 
  }

  Future<void> _initializePermissions() async {  
    // 请求麦克风和存储权限  
    await Permission.microphone.request();  
    await Permission.storage.request();  

    // 启用后台模式  
    const androidConfig = FlutterBackgroundAndroidConfig(  
      notificationTitle: "Recording Audio",  
      notificationText: "Recording is ongoing in the background.",  
      notificationImportance: AndroidNotificationImportance.high,  
    );  
    await FlutterBackground.initialize(androidConfig: androidConfig);  
    FlutterBackground.enableBackgroundExecution();  
  }

  @override  
  void dispose() {
    _rotationController.dispose();
    // 移除监听器
    globalHomeScreenEditNotifier.removeListener(_onEditStateChanged);
    _bluetoothManager.disconnectDevice(); 
    _recorder?.closeRecorder();  
    super.dispose();   
  }  
  
  // 当 globalHomeScreenEditNotifier 变化时刷新页面
  void _onEditStateChanged() {
    setState(() {});
  }

  // 显示消息提示  
  void _showSnackbar(String message) {  
    if(_isSnackbarVisible){
      Navigator.of(context).pop(); // 关闭之前的对话框
    }
    _isSnackbarVisible = true;
    showDialog(  
      context: context,  
      builder: (BuildContext context) {  
        return AlertDialog(  
          content: Text(message),  
          actions: [  
            TextButton(  
              child: const Text('确定'),  
              onPressed: () {  
                Navigator.of(context).pop(); // 关闭对话框  
                _isSnackbarVisible = false;
              },  
            ),  
          ],  
        );  
      },  
    );  
  } 

  // 开始蓝牙录音  
  Future<void> _startBleRecording() async {
    int timeoutSeconds = 0x0ff;
    final command = [0x01, timeoutSeconds >> 8 & 0xFF, timeoutSeconds & 0xFF];
    final SendCommandResult response = await _bluetoothManager.sendCommand(command); 
    await response.ShowCommandFeedback(context, response);
  }  

  // 停止蓝牙录音  
  Future<void> stopBleRecording() async { 
    final command = [0x02, 0x00];
    final SendCommandResult response = await _bluetoothManager.sendCommand(command); 
    await response.ShowCommandFeedback(context, response);
  }  

  // 开始手机录音 
  Future<void> _startPhotoRecording() async {  
    try {  
      var status = await Permission.microphone.request();  
      if (!status.isGranted) {  
        _showSnackbar('Microphone permission not granted');  
        return;  
      }  
      // 开启后台模式  
      const androidConfig = FlutterBackgroundAndroidConfig(  
        notificationTitle: "Recording Audio",  
        notificationText: "Recording is ongoing in the background.",  
        notificationImportance: AndroidNotificationImportance.high,  
      );  
      bool success = await FlutterBackground.initialize(androidConfig: androidConfig);  
      if (success) {  
        FlutterBackground.enableBackgroundExecution();  
      }  

      // 确保录音器已打开  
      if (_recorder != null) {  
        await _recorder!.openRecorder();  
      }  

      // 获取外部存储目录  
      final directory = await getExternalStorageDirectory();  
      // 创建子目录  
      final aimicDirectory = Directory('${directory!.parent.path}/pcm');  
      if (!await aimicDirectory.exists()) {  
        await aimicDirectory.create(recursive: true);  
      }  

      DateTime now = DateTime.now();  
      // 格式化文件名称为 audio_YYYYMMDD_HHMMSS.wav  
      _filePath =  
          '${aimicDirectory.path}/audio_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'  
          '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}.wav';  
      // 启动录音器  
      await _recorder!.startRecorder(toFile: _filePath);   // wav格式音频
      setState(() {  
        _isRecording = true;  
      });  
      print("开始手机录音，文件路径：$_filePath");
      //_homeScreenKey.currentState?.startRecording(false, _filePath!);
      RecordingService().startRecording(now, false, _filePath!); 
      //_showSnackbar('正在进行手机录音...');
    } catch (e) {  
      _showSnackbar('Error starting recording: $e');  
    }  
  }  

  // 停止手机录音
  Future<void> stopPhotoRecording() async {  
    try {  
      await _recorder!.stopRecorder();  
      // 保存录音信息  
      //_saveRecordingInfo();  
      print('Recorded file path: $_filePath');  
      await RecordingService().stopRecording(false, '', '', false);
      //_showSnackbar('手机录音结束，文件已保存到手机.');
      setState(() {  
        _isRecording = false;  
        globalCurrentIndex = 0; // 确保导航到首页  
      }); 
    } catch (e) {  
      _showSnackbar('Error stopping recording: $e');  
    }  
  }  
  
  
  Future<void> stopRecordingFunc() async {
    if (_bluetoothManager.getBluetoothConnectStatus() == false) {   
      await stopPhotoRecording();  // 手机录音  
    } else {   
      await stopBleRecording();  // 蓝牙录音  
    } 
  }

  // 切换页面的方法  
  void _onTabTapped(int index) {  
    setState(() {  
      globalCurrentIndex = index; // 更新当前的索引  
      selectedIndex = index;
    });  
  }  
  
  
  Widget _buildBluetoothIndicator() {
    return ValueListenableBuilder<bool>(
      // 监听连接状态变化
      valueListenable: _bluetoothManager.connectionStatusNotifier,
      builder: (context, isConnected, child) {
        return ValueListenableBuilder<bool>(
          // 监听自动连接状态
          valueListenable: _bluetoothManager.autoConnectingNotifier,
          builder: (context, isAutoConnecting, child) {
            // 控制动画启停
            if (isAutoConnecting) {
              _rotationController.repeat(); // 启动旋转动画
            } else {
              _rotationController.stop(); // 停止动画
            }
  
            return GestureDetector(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const DeviceInfoScreen()),
              ),
              child: Container(
                margin: const EdgeInsets.only(left: 0),
                padding: const EdgeInsets.all(4),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 35,
                      height: 35, 
                      child: Center(
                        child: Image.asset(
                          'assets/images/icon-aimic-s.png',
                          width: 24,
                          height: 24,
                        ),
                      ),
                    ),
                      // 自动连接指示器
                    if (isAutoConnecting)
                      Transform.scale(
                        scale: 0.9, // 缩放比例
                        child: RotationTransition(
                          turns: _rotationController,
                          child: const CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Color.fromARGB(255, 200, 200, 200)
                            ),
                          ),
                        ),
                      ),
  
                    // 连接状态指示器（外圈颜色，无填充）
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isConnected
                              ? const Color.fromARGB(255, 136, 235, 184).withOpacity(0.7) // 已连接时为浅蓝色
                              : const Color.fromARGB(255, 232, 236, 236).withOpacity(0.7), // 未连接时为灰色
                          width: isConnected 
                              ? 2.5
                              : 1.5
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }


  
  @override
  Widget build(BuildContext context) {
    bool isKeyboardVisible = MediaQuery.of(context).viewInsets.bottom > 0;
    return Scaffold(
      
      appBar: AppBar(
        toolbarHeight: 70, // 增加AppBar高度
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
               if (globalCurrentIndex == 3) const Color.fromARGB(255, 183, 224, 221)
               else  const Color.fromARGB(255, 178, 209, 224),// 渐变色起始

               if (globalCurrentIndex == 3) const Color.fromARGB(255, 59, 156, 185)
               else const Color.fromARGB(255, 57, 118, 199)// 渐变色结束
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: const [
              BoxShadow(
                color: Colors.black12,
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
        ),
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // 左侧用户头像（仅在ProfileScreen显示）
            if (globalCurrentIndex == 3)
            GestureDetector(
              onTap: () => // 跳转到用户详情
              Navigator.push(
                context,
                CupertinoPageRoute(builder: (context) => const UserDetailScreen()),
              ),
              child: const CircleAvatar(
                radius: 18,
                backgroundImage: AssetImage('assets/images/user_avatar.png'),
              ),
            )
            else _buildBluetoothIndicator(),
            
            const SizedBox(width: 10),
             
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.2),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  //Icon(Icons.mic_none, color: Colors.white, size: 20),
                  //SizedBox(width: 8),
                  if (globalCurrentIndex == 3)const Text(
                    '个人中心',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 20,
                      letterSpacing: 1.2,
                      shadows: [
                        Shadow(
                          color: Colors.black26,
                          blurRadius: 2,
                          offset: Offset(1, 1),
                        ),
                      ],
                    ),
                  )
                  else Text(
                    widget.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 20,
                      letterSpacing: 1.2,
                      shadows: [
                        Shadow(
                          color: Colors.black26,
                          blurRadius: 2,
                          offset: Offset(1, 1),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(width: 1), 
          ],
        ),
        actions: [
          // 右侧">"按钮（仅在ProfileScreen显示）
          if (globalCurrentIndex == 3)
          IconButton(
            icon: const Icon(Icons.chevron_right, color: Colors.white),
            onPressed: () => Navigator.push(
              context,
              CupertinoPageRoute(builder: (context) => const UserDetailScreen()),
            ),
          )
          else Container(   // const SizedBox.shrink(),
            margin: const EdgeInsets.only(right: 5),
                       
            child: IconButton(
              icon: Stack(
                children: [
                  Icon(Icons.search, size: 28, color: Colors.white.withOpacity(0.5)),
                ],
              ),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const SearchPage()),
                );
              },
            ),
          ),

        ],
      ),

      body: _pages[globalCurrentIndex],
  
      // BottomNavigationBar with floating button embedded
      bottomNavigationBar: globalHomeScreenEditNotifier.value
        ? null
        : SizedBox(
        height: 65, // 原高度的三分之二（例如，原为 56.0，现在 56.0 * 2 / 3 = 37.33）
        child: BottomAppBar(
          shape: CustomNotchedShape(), // 使用自定义的 NotchedShape
          notchMargin: 4.0, // 凹槽周围的边距，确保 FAB 匹配得更自然
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: <Widget>[
              IconButton(
                //icon: const Icon(Icons.home_outlined, color: Colors.grey, size: 30.0,),
                icon: Icon(Icons.home_outlined, size: 25.0,
                  color: selectedIndex == 0
                      ? Colors.black // 选中时为黑色
                      : Colors.grey), // 未选中时为灰色
                onPressed: () => _onTabTapped(0),
              ),
              const SizedBox(width: 64), // Space for the floating button
              
              IconButton(
                //icon: const Icon(Icons.person_outlined, color: Colors.grey, size: 30.0,),
                icon: Icon(Icons.person_outlined, size: 25.0,
                  color: selectedIndex == 3
                      ? Colors.black
                      : Colors.grey),
                onPressed: () => _onTabTapped(3),
              ),
            ],
          ),
        ),
      ),
  
      floatingActionButton: globalHomeScreenEditNotifier.value
        ? null
        : Visibility(
        visible: !isKeyboardVisible,
        child: Transform.translate(
          // 设置位移
          offset: const Offset(0, 18), // 向下移动 18 像素，X轴方向不变
          child: Transform.scale(
            scale: 0.8, // 将按钮大小减小五分之一
            child: FloatingActionButton(
              onPressed: () {
                // 按钮的点击逻辑
                print("Floating Action Button Pressed");
                // 弹出选择对话框  
                showFloatingActionDialog(context); 
              },
              backgroundColor: const Color.fromARGB(255, 94, 185, 192),
              shape: const CircleBorder(), // 按钮背景颜色设置为红色
              child: const Icon(
                Icons.add, // "+" 号图标
                size: 25.0, // 图标大小
                color: Colors.white, // 图标颜色为白色
              ), // 确保按钮保持标准圆形
            ),
          ),
        ),
      ),
      
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked, // Center the FAB in the BottomAppBar

    );
  }
  
  
  void realRecordFunc() async{
    bool realFlag = false;
    if (_bluetoothManager.getBluetoothConnectStatus() == true){
      final command = [0x0D, 0x11]; // 实时转写启动命令  
      final response = await _sendBluetoothCommand(command);
      print("已发送实时转写启动命令: $command "); 
      if (response.isNotEmpty && response[0] == 0x0D && response[1] == 0x11 && response[2] == 0x01) {  
         realFlag = true;
      }
    }else{
      realFlag = true;
    }
    
    if(realFlag == false){
      // 弹出提示框  
      showDialog(  
        context: context,  
        builder: (BuildContext context) {  
          return AlertDialog(  
            title: const Text("提示"),  
            content: const Text("设备进入实时转写模式失败,请重试."),  
            actions: [  
              TextButton(  
                onPressed: () {  
                  Navigator.of(context).pop(); // 关闭提示框  
                },  
                child: const Text("确定"),  
              ),  
            ],  
          );  
        },  
      ); 
    }
    else{
      if(globalReleaseOutside == true) return;
      globalRealRecMode = true;
      Navigator.push(  
        context,  
        MaterialPageRoute(builder: (context) => const RealRecordScreen()),  
      ).then((shouldRefresh) async{  
        if (shouldRefresh == true) {  
          // 模拟点击底部导航栏的第一个标签  
          print("_onTabTapped(0) action."); 
          //_onTabTapped(0); 
          setState(() {  
            globalCurrentIndex = 0; // 更新当前的索引 
            // 从全局服务类中加载录音列表  
            RecordingService().recordings = RecordingService().recordings;  
          });
         
        }  
      });
    }
  }
  
  void showAlertAutoUpload(){
    showDialog(  
      context: context,  
      builder: (BuildContext context) {  
        return AlertDialog(  
          title: const Text("提示"),  
          content: const Text("正在上传文件，请稍后再操作."),  
          actions: [  
            TextButton(  
              onPressed: () {  
                Navigator.of(context).pop(); // 关闭对话框  
              },  
              child: const Text("确定"),  
            ),  
          ],  
        );  
      },  
    ); 
  }
   
  void showFloatingActionDialog(BuildContext context1) {  
    showModalBottomSheet(  
      context: context1,  
      shape: const RoundedRectangleBorder(  
        borderRadius: BorderRadius.vertical(  
          top: Radius.circular(16.0), // 圆角  
        ),  
      ),  
      backgroundColor: Colors.white, // 背景颜色  
      builder: (BuildContext context) {  
        return SafeArea(  
          child: Column(  
            mainAxisSize: MainAxisSize.min,  
            children: [  
              _buildListTile(  
                icon: _isRecording ? Icons.stop : Icons.mic,  
                color: _isRecording ? Colors.red :  Colors.blue,  
                title: _isRecording ? "正在录音" : "开始录音", 
                
                onTap: () async {  
                  Navigator.of(context).pop(); 
                  if(globalAutoUpload == true){showAlertAutoUpload(); return;}
                  print("开始录音");  
                  if(_isRecording == false){
                    if (_bluetoothManager.getBluetoothConnectStatus() == false) {  
                      // 手机录音  
                      await _startPhotoRecording();  
                    } else {  
                      // 蓝牙录音  
                      await _startBleRecording();  
                    } 
                  }
                  
                  // 获取最新录音记录  
                  final recordings = RecordingService().recordings;  
                  Map<String, dynamic> latestRecording = recordings.isNotEmpty  
                    ? recordings.last  
                    : {"title": "录音标题", "duration": "00:00:00"};
                  // 弹出录音对话框  
                  showDialog(  
                    context: context1,  
                    barrierDismissible: false, // 禁止点击背景关闭  
                    builder: (BuildContext context) {  
                      return RecordingDialog(
                        recording: latestRecording, 
                        onStopRecording: stopRecordingFunc,
                      );  
                    },  
                  ); 
                  
                },  
              ),  
              const Divider(color: Color.fromARGB(255, 223, 221, 221), thickness: 1, indent: 4, endIndent: 4),  
              _buildListTile(  
                icon: Icons.transcribe,  
                color: Colors.green,  
                title: "实时转写",  
                onTap: () {  
                  if (globalRecordingTitle.isNotEmpty) {  
                    // 如果正在录音，则弹出提示对话框  
                    showDialog(  
                      context: context,  
                      builder: (BuildContext context) {  
                        return AlertDialog(  
                          title: const Text("提示"),  
                          content: const Text("正在录音，请先停止录音后再操作."),  
                          actions: [  
                            TextButton(  
                              onPressed: () {  
                                Navigator.of(context).pop(); // 关闭对话框  
                              },  
                              child: const Text("确定"),  
                            ),  
                          ],  
                        );  
                      },  
                    );  
                  } else {  
                    // 如果没有正在录音，调用 realRecordFunc  
                    Navigator.of(context).pop();  
                    print("实时转写");  
                    if(globalAutoUpload == false){realRecordFunc();}
                    else {
                      showAlertAutoUpload();
                    }
                  }  
                },  
              ),  
              const Divider(color: Color.fromARGB(255, 223, 221, 221), thickness: 1, indent: 4, endIndent: 4),  
              _buildListTile(  
                icon: Icons.audiotrack,  
                color: Colors.orange,  
                title: "导入音频",  
                onTap: () {  
                  Navigator.of(context).pop();  
                  print("导入音频");  
                },  
              ),  
              const Divider(color: Color.fromARGB(255, 223, 221, 221), thickness: 1, indent: 4, endIndent: 4),  
              _buildListTile(  
                icon: Icons.cancel,  
                color: Colors.red,  
                title: "取消",  
                onTap: () {  
                  Navigator.of(context).pop();  
                  print("取消");  
                },  
              ),  
            ],  
          ),  
        );  
      },  
    );  
  }  

  Widget _buildListTile({  
    required IconData icon,  
    required Color color,  
    required String title,  
    required VoidCallback onTap,  
  }) {  
    return InkWell(  
      onTap: onTap, // 添加点击逻辑  
      splashColor: color.withOpacity(0.2), // 水波纹颜色  
      highlightColor: color.withOpacity(0.1), // 高亮颜色  
      child: Padding(  
        padding: const EdgeInsets.symmetric(vertical: 12.0), // 减小 ListTile 高度 (原高度的 3/4)  
        child: Row(  
          children: [  
            const SizedBox(width: 16), // 添加左边距  
            Icon(icon, color: color),  
            const SizedBox(width: 16), // 图标和文本之间的间距  
            Expanded(  
              child: Text(  
                title,  
                style: const TextStyle(fontSize: 16.0, fontWeight: FontWeight.w500),  
              ),  
            ),  
          ],  
        ),  
      ),  
    );  
  }

   
  Future<void> showCustomAlertDialog({  
    required BuildContext context,  
    required String title,  
    required String content,  
    required List<int> command, // 用于发送的命令  
    required Function(CommandStatus) onCommandResult, // 处理结果的回调函数  
  }) {  
    return showDialog(  
      context: context,  
      builder: (BuildContext context) {  
        return AlertDialog(  
          title: Text(title),  
          content: Text(content),  
          actions: [  
            TextButton(  
              child: const Text("取消"),  
              onPressed: () {  
                // 选择 "取消"，关闭对话框  
                Navigator.of(context).pop();  
              },  
            ),  
            TextButton(  
              child: const Text("确定"),  
              onPressed: () async {  
                // 选择 "确定"，关闭对话框  
                Navigator.of(context).pop();  
  
                // 发送停止录音命令  
                final SendCommandResult response = await _bluetoothManager.sendCommand(command);  
  
                // 调用处理返回结果的回调函数  
                onCommandResult(response.status);  
              },  
            ),  
          ],  
        );  
      },  
    );  
  }
   
}


class CustomNotchedShape extends NotchedShape {
  @override
  Path getOuterPath(Rect host, Rect? guest) {
    // 如果 guest (浮动按钮) 不存在，直接返回 host 的矩形区域
    if (guest == null) {
      return Path()..addRect(host);
    }

    // 计算浮动按钮的相关参数
    final double guestCenterX = guest.center.dx; // FloatingActionButton 圆心的 X 坐标（水平居中）
    //final double guestCenterY = guest.center.dy; // FloatingActionButton 圆心的 Y 坐标
    const double desiredOffsetY = 0.0; // 目标水平线的偏移，用于位置对齐，可根据需求调整
    const double notchPadding = 8.0; // 凹槽边距，避免凹槽太贴近 FloatingActionButton
    final double notchRadius = guest.width / 2.5 + notchPadding; // 圆形凹槽的半径（与按钮大小匹配）

    // 创建一个路径并添加宿主 (BottomAppBar) 的矩形区域
    final Path path = Path()..addRect(host);

    // 重新计算目标中心点，使浮动按钮的圆心水平对其 IconButton 的圆心
    final double targetNotchCenterY = host.center.dy + desiredOffsetY; // BottomAppBar 中心点 + 偏移量调整
    final double adjustedNotchCenterY = targetNotchCenterY;

    // 在路径上添加一个圆形凹槽
    path.addOval(
      Rect.fromCircle(
        center: Offset(guestCenterX, adjustedNotchCenterY), // 修改凹槽中心点以适配 FloatingActionButton
        radius: notchRadius, // 按钮的半径加上预留内边距
      ),
    );

    return path;
  }
}
