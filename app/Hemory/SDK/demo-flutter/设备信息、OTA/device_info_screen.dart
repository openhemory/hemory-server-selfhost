import 'package:flutter/material.dart';
import 'BluetoothManager.dart';
import 'BluetoothSearchPage.dart';
import 'dart:io';
import 'SendCommandResult.dart';
import 'package:flutter/cupertino.dart'; 
import 'globals.dart';
import 'settings_manager.dart'; // 导入 SettingsManager 
import 'package:path_provider/path_provider.dart';
//import 'dart:math' as math;
//import 'wifi_manager.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
//import 'package:crypto/crypto.dart';
import 'dart:async'; // 确保导入async包


class DeviceInfoScreen extends StatefulWidget {
  const DeviceInfoScreen({super.key});

  @override
  _DeviceInfoScreenState createState() => _DeviceInfoScreenState();
}

class _DeviceInfoScreenState extends State<DeviceInfoScreen> {
  bool _isConnected = false;
  
  String _batteryLevel = "未知"; // 默认电池电量
  String _firmwareVersion = "未知"; // 默认固件版本
  String _saveSpace = "未知"; // 默认存储空间
  bool _recordAndUploadEnabled = false; // 边录音边上传开关状态
  final SettingsManager _settingsManager = SettingsManager(); // 实例化 SettingsManager 
  
  @override
  void initState() {
    super.initState();
    _fetchDeviceTypeFromFile(); // 从文件获取设备类型
    if(globalRecordMode == "边录音边上传"){
      _recordAndUploadEnabled = true;
    }else {_recordAndUploadEnabled = false;}
    _checkConnectionStatus();
  }
  
  
  // 从文件读取设备类型
  Future<void> _fetchDeviceTypeFromFile() async {
    try {
      final directory = await getExternalStorageDirectory();
      final file = File('${directory!.parent.path}/devType.txt');
      
      if (await file.exists()) {
        final content = await file.readAsString();
        setState(() {
          globalDeviceType = content.isNotEmpty ? content : 'ARP301';
        });
      } else {
        setState(() {
          globalDeviceType = 'ARP301'; // 文件不存在时使用默认值
        });
      }
    } catch (e) {
      print("读取设备类型文件失败: $e");
      setState(() {
        globalDeviceType = 'ARP301'; // 异常时使用默认值
      });
    }
  }
  
   
  void _fetchServerFirmwareVersion() async {
    try {
      // 清理和解析版本字符串
      String cleanedVersion = _firmwareVersion.replaceAll(' ', '');
      if (!cleanedVersion.startsWith('v')) {
        print("非法固件版本格式");
        setState(() {
          globalOtaStatus = {
            '8711': {'needUpdate': false, 'url': ''},
            '202': {'needUpdate': false, 'url': ''},
            '3085': {'needUpdate': false, 'url': ''},
          };
        });
        return;
      }
      cleanedVersion = cleanedVersion.substring(1);
      List<String> parts = cleanedVersion.split('.');
      
      // 保证至少有3个部分，空的部分补空字符串
      while (parts.length < 3) {
        parts.add('');
      }

      // 解析版本号（空字符串视为0）
      final verCode3085 = int.tryParse(parts[0]) ?? 0;
      final verCode8711 = parts.length >= 2 ? (int.tryParse(parts[1]) ?? 0) : 0;
      final verCode202 = parts.length >= 3 ? (int.tryParse(parts[2]) ?? 0) : 0;

      // 构造请求参数
      final requestBody = {
        "customer": globalCustomer, // 根据实际客户信息修改
        "verCode8711": verCode8711.toString(),
        "verCode202": verCode202.toString(),
        "verCode3085": verCode3085.toString(),
      };
      print("服务器请求body: $requestBody");
      
      // 发送POST请求（保持原有代码不变）
      final response = await http.post(
        //Uri.parse('http://120.48.73.24/cloud/check_ota8711_update'), 
        Uri.parse('http://$globalServerIp/cloud/check_ota8711_update'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(requestBody),
      );

      print("服务器响应体: ${response.body}");

      // 处理响应（保持原有代码不变）
      if (response.statusCode == 200) {
        print("服务器响应success: ${response.statusCode}");
        final jsonResponse = jsonDecode(response.body);
        if (jsonResponse['result'] == '1' && jsonResponse['info'] is Map) {
          final info = jsonResponse['info'] as Map<String, dynamic>;
          setState(() {
            globalOtaStatus['8711'] = {
              'needUpdate': info['upgrade8711'] == '1',
              'url': info['href8711'] ?? ''
            };
            globalOtaStatus['202'] = {
              'needUpdate': info['upgrade202'] == '1',
              'url': info['href202'] ?? ''
            };
            globalOtaStatus['3085'] = {
              'needUpdate': info['upgrade3085'] == '1',
              'url': info['href3085'] ?? ''
            };
          });
        }
        return;
      } else {
        throw Exception('Failed to fetch server version');
      }
    } catch (e) {
      print('版本检查失败: $e');
      setState(() {
        globalOtaStatus = {
          '8711': {'needUpdate': false, 'url': ''},
          '202': {'needUpdate': false, 'url': ''},
          '3085': {'needUpdate': false, 'url': ''},
        };
      });
    }
  }

   
  // 版本对比逻辑
  bool get _hasAnyUpdate {
    return globalOtaStatus['8711']!['needUpdate'] ||
           globalOtaStatus['202']!['needUpdate'] ||
           globalOtaStatus['3085']!['needUpdate'];
  }

  void _checkConnectionStatus() async {
    final manager = BluetoothManager();
    setState(() {
      _isConnected = manager.getBluetoothConnectStatus();
    });
    if(_isConnected){
      await _loadDeviceInfo(); // 初始化时加载设备信息
      print('准备查询固件升级信息');
      _fetchServerFirmwareVersion();  //查询固件升级信息      
    }
  }
  
  // 检查 devConnect.txt 文件是否存在
  Future<bool> _isDeviceInfoFileExists() async {
    final directory = await getExternalStorageDirectory();
    final file = File('${directory!.parent.path}/devConnect.txt');
    return await file.exists();
  }

  // 统一加载设备信息的方法
  Future<void> _loadDeviceInfo() async {
    final bluetoothManager = BluetoothManager();
    // 获取电池电量
    await _fetchBatteryLevel(bluetoothManager);
    // 获取固件版本
    await _fetchFirmwareVersion(bluetoothManager);
    // 获取存储空间
    await _fetchStorageSpace(bluetoothManager);
  }
  
  
  Future<void> _saveSettings() async {  
    Map<String, String> settings = {  
      'recordMode': globalRecordMode,  
      //'recordDuration': _recordDuration!,  
      //'usbMode': _usbMode!,  
      //'aiModel': _aiModel!,  
      //'language': _language!,  
    };  
    await _settingsManager.saveSettings(settings); // 保存设置到文件  
  }  

  // 获取电池电量
  Future<void> _fetchBatteryLevel(BluetoothManager bluetoothManager) async {
    final batteryCommand = [0xE1];
    final SendCommandResult batteryResponse = await bluetoothManager.sendCommand(batteryCommand);

    if (batteryResponse.response != null && batteryResponse.response![0] == 0xE1) {
      setState(() {
        _batteryLevel = "${batteryResponse.response![1]}%";
      });
    }
  }

  // 获取固件版本
  Future<void> _fetchFirmwareVersion(BluetoothManager bluetoothManager) async {
    final versionCommand = [0xE3];
    print("发送获取固件版本指令: $versionCommand");
    final SendCommandResult versionResponse = await bluetoothManager.sendCommand(versionCommand);

    if (versionResponse.response != null && versionResponse.response![0] == 0xE3) {
      final versionBytes = versionResponse.response!.sublist(1, 10);
      print("version response bytes: $versionBytes ");
      //final version = '${String.fromCharCodes(versionBytes).trim()}';
      // 将0替换为'0'的ASCII码（48），并生成字符串
      final processedBytes = versionBytes.map((b) => b == 0 ? 0x30 : b);
      final version = String.fromCharCodes(processedBytes).trim();

      print("固件version : $version ");
      setState(() {
        _firmwareVersion = version;
      });
    }
  }

  // 获取存储空间
  /*Future<void> _fetchStorageSpace(BluetoothManager bluetoothManager) async {
    final spaceCommand = [0xE8];
    final SendCommandResult spaceResponse = await bluetoothManager.sendCommand(spaceCommand);

    if (spaceResponse.response != null && spaceResponse.response![0] == 0xE8) {
      final dataLength = spaceResponse.response![1];
      final spaceBytes = spaceResponse.response!.sublist(3, 2 + dataLength);
      final spaceInfo = String.fromCharCodes(spaceBytes).trim();

      // 解析已用空间和总容量
      final parts = spaceInfo.split('/');
      if (parts.length == 2) {
        final usedSpaceKB = int.tryParse(parts[0]) ?? 0;
        final totalSpaceKB = int.tryParse(parts[1]) ?? 0;
        final totalSpaceMB = (totalSpaceKB / 1024).toStringAsFixed(0);
        final vSpace = '$usedSpaceKB KB已用 / $totalSpaceMB MB';

        setState(() {
          _saveSpace = vSpace;
        });
      }
    }
  }*/
  
  
  // 获取存储空间
  Future<void> _fetchStorageSpace(BluetoothManager bluetoothManager) async {
    final spaceCommand = [0xE8];
    final SendCommandResult spaceResponse = await bluetoothManager.sendCommand(spaceCommand);
  
    if (spaceResponse.response != null && spaceResponse.response![0] == 0xE8) {
      final dataLength = spaceResponse.response![1];
      
      // 添加边界检查，确保有足够的数据
      if (spaceResponse.response!.length >= 2 + dataLength) {
        final spaceBytes = spaceResponse.response!.sublist(3, 2 + dataLength);
        final spaceInfo = String.fromCharCodes(spaceBytes).trim();
  
        // 解析已用空间和总容量
        final parts = spaceInfo.split('/');
        if (parts.length == 2) {
          final usedSpaceKB = int.tryParse(parts[0]) ?? 0;
          final totalSpaceKB = int.tryParse(parts[1]) ?? 0;
          final totalSpaceMB = (totalSpaceKB / 1024).toStringAsFixed(0);
          final vSpace = '$usedSpaceKB KB已用 / $totalSpaceMB MB';
  
          setState(() {
            _saveSpace = vSpace;
          });
        } else {
          setState(() {
            _saveSpace = "格式错误";
          });
        }
      } else {
        // 响应数据长度不足，设置默认值或错误消息
        setState(() {
          _saveSpace = "数据不完整";
        });
      }
    } else {
      // 响应无效，设置默认值
      setState(() {
        _saveSpace = "未知";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        //title: Text("设备信息", ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      
      backgroundColor: Colors.grey[200],
      body: SingleChildScrollView(
        child: Column(
          children: [
            const SizedBox(height: 20),
            SizedBox(
              height: 180,
              child: Image.asset(
                globalDeviceType == 'ARP301' ? 'assets/images/aimic-ka.png' :  
                globalDeviceType == 'ARP300' ? 'assets/images/aimic.png' :  
                'assets/images/aimic-ka.png' // 默认图片，可按需替换  
              
              ),
            ),
            _buildConnectionStatus(),
            if (!_isConnected) _buildUnconnectedContent(),
            if (_isConnected) _buildConnectedContent(context),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectionStatus() {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.bluetooth,
            size: 14,
            color: _isConnected ? Colors.green : Colors.grey,
          ),
          const SizedBox(width: 8),
          Text(
            _isConnected ? "已连接" : "未连接",
            style: TextStyle(
              color: _isConnected ? Colors.green : Colors.grey,
              fontSize: 16,
              fontWeight: FontWeight.bold
            ),
          ),
        ],
      ),
    );
  }

 
  Widget _buildUnconnectedContent() {
    return FutureBuilder<bool>(
      future: _isDeviceInfoFileExists(), // 检查 devConnect.txt 文件是否存在
      builder: (context, snapshot) {
        // 如果正在加载，显示加载指示器
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
  
        // 如果发生错误，显示错误信息
        if (snapshot.hasError) {
          return Center(
            child: Text("检查设备信息失败: ${snapshot.error}"),
          );
        }
  
        // 如果文件不存在，显示设备绑定按钮
        if (!snapshot.hasData || !snapshot.data!) {
          return Column(
            children: [
              _buildSection(
                title: "产品信息",
                children: [
                  _buildInfoRow("产品型号", globalDeviceType),
                  _buildInfoRow("序列号", "2025010112345"),
                  _buildClickableTile(
                    context: context,
                    title: '产品手册',
                    fileName: '产品手册.txt',
                  ),
                ],
              ),
              _buildSection(
                title: "版本信息",
                children: [
                  _buildInfoRow("WIFI版本", "v1.0"),
                  _buildInfoRow("蓝牙版本", "v5.3"),
                ],
              ),
              
              _buildSection(
                title: "设备配置",
                children: [
                  _buildConfigButton(
                    title: "设备绑定",
                    buttonColor: const Color.fromARGB(255, 147, 187, 176),
                    onPressed: _handleDeviceBind,
                  ),
                ],
                
              ),
              
            ],
          );
        }
  
        // 如果文件存在，不显示设备绑定按钮
        return Column(
          children: [
            _buildSection(
              title: "产品信息",
              children: [
                _buildInfoRow("产品型号", globalDeviceType),
                _buildInfoRow("序列号", "2025010112345"),
                _buildClickableTile(
                  context: context,
                  title: '产品手册',
                  fileName: '产品手册.txt',
                ),
              ],
            ),
            _buildSection(
              title: "版本信息",
              children: [
                _buildInfoRow("WIFI版本", "v1.0"),
                _buildInfoRow("蓝牙版本", "v5.3"),
              ],
            ),
          ],
        );
      },
    );
  }
  
  
  Future<bool> _showConfirmationDialog(String action) async {
       
    return await showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text('确认$action', 
            style: const TextStyle(  fontSize: 18, fontWeight: FontWeight.w500, ),
          ),
          content: Text('确定要$action吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false), // 取消
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true), // 确认
              child: const Text('确定', style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );
    
  }

  Widget _buildConnectedContent(BuildContext context) {
    return Column(
      children: [
        _buildSection(
          title: "设备状态",
          children: [
            _buildInfoRow("电池电量", _batteryLevel),
            _buildInfoRow("存储空间", _saveSpace),
          ],
        ),
        _buildSection(
          title: "产品信息",
          children: [
            _buildInfoRow("产品型号", globalDeviceType),
            _buildInfoRow("序列号", "2025010112345"), 
            _buildClickableTile(context: context, title: '产品手册', fileName: '产品手册.txt'),  
          ],
        ),
        _buildSection(
          title: "版本信息",
          children: [
            _buildInfoRow("固件版本", _firmwareVersion, isVersion: true),
            _buildInfoRow("WIFI版本", "v1.0"),
            _buildInfoRow("蓝牙版本", "v5.3"),
          ],
        ),
                
        _buildSection(
          title: "设备配置",
          children: [
            _buildSwitchSetting(
              title: "边录音边上传",
              value: _recordAndUploadEnabled,
              onChanged: (value) {
                setState(() {
                  _recordAndUploadEnabled = value;
                });
              },
              
            ),
            _buildSwitchSetting(
              title: "U盘模式",
              value: globalUDiskMode,
              onChanged: (value) {
                setState(() {
                  globalUDiskMode = value;
                });
              },
            ),

            _buildSwitchSetting(
              title: "WiFi模式",
              value: globalWifiMode,
              onChanged: (value) {
                setState(() {
                  globalWifiMode = value;
                });
              },
            ),

            _buildSwitchSetting(
              title: "WiFi天线切换",
              value: globalWifiSw,
              onChanged: (value) {
                setState(() {
                  globalWifiSw = value;
                });
              },
            ),

            _buildSwitchSetting(
              title: "FOD读写测试",
              value: globalTestMode,
              onChanged: (value) {
                setState(() {
                  globalTestMode = value;
                });
              },
            ),

            _buildConfigButton(
              title: "设备重启",
              buttonColor: const Color.fromARGB(255, 191, 190, 197),
              onPressed: _handleReboot, 
            ),

            _buildConfigButton(
              title: "TA202固件更新",
              buttonColor: const Color.fromARGB(255, 170, 192, 166),
              onPressed: () => _handleTa202UpdateSingle(context), // 使用匿名函数传递context
            ),
            
            /*_buildConfigButton(
              title: "8711固件更新",
              buttonColor: const Color.fromARGB(255, 170, 192, 166),
              onPressed: () => _handle8711Update(context), // 使用匿名函数传递context
            ),*/
            
            _buildConfigButton(
              title: "恢复出厂设置",
              buttonColor: const Color.fromARGB(255, 179, 214, 188),
              onPressed: _handleRecovery,
            ),
            
            _buildConfigButton(
              title: "设备解绑",
              buttonColor: const Color.fromARGB(255, 219, 210, 179),
              onPressed: _handleUnbind,
            ),
            _buildConfigButton(
              title: "断开连接",
              buttonColor: const Color.fromARGB(255, 149, 196, 207),
              onPressed: _handleDisconnect,
            ),
          
          ],
        ),
        
      ],
    );
  }
  
  Widget _buildSwitchSetting({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 14),
            ),
          ),
          Transform.scale(
            scale: 0.7, // 调整开关大小
            child: CupertinoSwitch(
              value: value,
              activeTrackColor: Colors.blue, // 开启状态颜色
              inactiveTrackColor: Colors.grey[300], // 关闭状态颜色
              onChanged: (newValue) async {
                // 更新本地状态
                setState(() {
                  onChanged(newValue);
                });
  
                // 根据开关状态下发配置指令
                List<int> command;
                if (title == "边录音边上传") {
                  command = newValue ? [0x0D, 0x10] : [0x0D, 0x01];
                } else if (title == "U盘模式") {
                  command = newValue ? [0xE4, 0x01] : [0xE4, 0x00];
                } else if (title == "WiFi模式") {
                  command = newValue ? [0xF3, 0x01] : [0xF3, 0x00];
                } else if (title == "WiFi天线切换") {
                  command = newValue ? [0x13, 0x1F] : [0x13, 0x1E];
                } else if (title == "FOD读写测试") {
                  command = newValue ? [0xF2, 0x01] : [0xF2, 0x00];
                } else {
                  return; // 未知配置项，不处理
                }
                
                final bluetoothManager = BluetoothManager();
                if (title == "WiFi天线切换") {
                    List<int> command2 = [0x1B, 0x1B, 0x30];
                    SendCommandResult response2 = await bluetoothManager.sendCommandTune(command2);
                    if ( response2.response != null && response2.response![0] == 0x1B && response2.response![2] == 0x01 ) {
                        print("写入新板标志成功n");
                    }else{
                        print("写入新板标志失败n，请重试");
                    }
                    await Future.delayed(const Duration(milliseconds: 300));
                    response2 = await bluetoothManager.sendCommandTune(command);
                    if ( response2.response != null && response2.response![0] == 0x13 && response2.response![2] == 0x01 ) {
                        print("天线切换成功n");
                    }else{
                        setState(() {
                          onChanged(!newValue);
                        });
                        _showMessage("天线切换失败，请重试");
                    }
                    return;
                }
                
                // 发送指令
                final SendCommandResult response = await bluetoothManager.sendCommand(command);
  
                // 处理设备响应
                if (response.status != CommandStatus.success) {
                  // 如果指令下发失败，回滚开关状态
                  setState(() {
                    onChanged(!newValue);
                  });
                  _showMessage("设置失败，请重试");
                }else{
                  
                  if( title == "FOD读写测试" && response.response != null ){
                    if(command[1] == 0x01 && response.response![1] == 0x0){
                      // write success
                      showDialog(
                        context: context,
                        barrierDismissible: false,
                        builder: (BuildContext context) {
                          Future.delayed(const Duration(milliseconds: 1500), () {
                            Navigator.of(context).pop();
                          });
                          return AlertDialog(
                            content: Text("数据写入成功"),
                          );
                        },
                      );
                    }else if(command[1] == 0x01 && response.response![1] != 0x0){
                      // write fail    
                      showDialog(
                        context: context,
                        builder: (BuildContext context) {
                          return AlertDialog(
                            content: Text("数据写入失败"),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text("确定"),
                              ),
                            ],
                          );
                        },
                      );
                    }else if(command[1] == 0x00 && response.response![1] == 0xff){
                      // read fail  
                      showDialog(
                        context: context,
                        builder: (BuildContext context) {
                          return AlertDialog(
                            content: Text("数据读取失败"),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text("确定"),
                              ),
                            ],
                          );
                        },
                      );
                    }else if(command[1] == 0x00 && response.response![1] != 0xff){
                      // read success
                      String hexValue = "0x${response.response![1].toRadixString(16).toUpperCase().padLeft(2, '0')}";
                      showDialog(
                        context: context,
                        builder: (BuildContext context) {
                          return AlertDialog(
                            content: Text(
                              "数据读取成功\n返回数据: $hexValue",
                              style: const TextStyle(fontSize: 18),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text("确定"),
                              ),
                            ],
                          );
                        },
                      );
                    }
                  }
                  
                  if (title == "边录音边上传") {
                    if(newValue) {
                      globalRecordMode = "边录音边上传";
                    }else{
                      globalRecordMode = "仅录音";
                    }
                    _saveSettings();
                  }
                }
              },
            ),
          ),
        ],
      ),
    );
  }
  
  
  // 统一配置按钮组件
  Widget _buildConfigButton({
    required String title,
    required Color buttonColor,
    required Future<bool> Function() onPressed,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 14,
              color: Color.fromARGB(134, 41, 40, 40),
            ),
          ),
          
          Transform.scale(  
            scale: 0.7, // 将按钮大小缩小到原来的 70%  
            child: CupertinoButton(  
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),  
              borderRadius: BorderRadius.circular(20),  
              color: buttonColor,  
              child: const Text(  
                "执行",  
                style: TextStyle(fontSize: 18),  
              ),  
              onPressed: () async {  
                //await onPressed(); // 确保 onPressed 的类型为 Future<void> 来避免错误  
                //if (mounted) Navigator.pop(context);  
                final confirm = await onPressed();
                if (confirm) {if (mounted) Navigator.pop(context);}
                
              },  
            ),  
          ),
         
        ],
      ),
    );
  }
  
  // 修改设备绑定处理方法
  Future<bool> _handleDeviceBind() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => BluetoothSearchPage(
          onDeviceConnected: (device) => _checkConnectionStatus(),
          ble: BluetoothManager().ble,
        ),
      ),
    );
    return true;
  }
  
  // 设备解绑处理方法
  Future<bool> _handleUnbind() async {
    final confirm = await _showConfirmationDialog("设备解绑");
    if (!confirm) return false; // 如果用户取消，直接返回
    
    // 构建设备解绑命令
    await Future.delayed(const Duration(milliseconds: 20));
    List<int> bindCmd = [0x0b, 0x00];  //LED指示
    final bluetoothManager = BluetoothManager();
    bluetoothManager.sendCommand(bindCmd);
    //await _sendBluetoothCommand(bindCmd);      
    //await Future.delayed(Duration(milliseconds: 50));
      
    final directory = await getExternalStorageDirectory();
    final fileSnid = File('${directory!.parent.path}/snid.ini');
    if (await fileSnid.exists()) {
      print("设备snid解绑成功.");    
      // 清除保存的设备信息
      final file = File('${directory.parent.path}/devConnect.txt');
      if (await file.exists()) {
        await file.delete();
      }
      await fileSnid.delete();
      print("devConnect.txt和snid.ini删除成功.");
        
      await Future.delayed(const Duration(milliseconds: 200)); 
      //final bluetoothManager = BluetoothManager();
      await bluetoothManager.disconnectDevice();
    }
    return true;
  }
  
  // 修改断开连接处理方法
  Future<bool> _handleDisconnect() async {
    final confirm = await _showConfirmationDialog("断开连接");
    if (!confirm) return false; // 如果用户取消，直接返回
    final bluetoothManager = BluetoothManager();
    await bluetoothManager.disconnectDevice();
    //if (mounted) Navigator.pop(context);
    return true;
  }
  
  
  Future<Map<String, dynamic>> _showConfirmationDialogPlus(String action) async {
    bool keepRecordings = false; // 默认关闭保留录音
  
    return await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Text('确认$action', 
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start, 
                children: [                  
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      const Text('保留设备端录音文件',
                        style: TextStyle(fontSize: 12, )
                      ),
                      const Spacer(),
                      Transform.scale(
                        scale: 0.7,
                        child: CupertinoSwitch(
                          value: keepRecordings,
                          activeTrackColor: Colors.blue,
                          inactiveTrackColor: Colors.grey[300],
                          onChanged: (value) => setState(() => keepRecordings = value),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text('确定要$action吗？'),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop({'confirm': false}),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop({
                    'confirm': true,
                    'keepRecordings': keepRecordings
                  }),
                  child: const Text('确定', style: TextStyle(color: Colors.red)),
                ),
              ],
            );
          },
        );
      },
    ) ?? {'confirm': false};
  }


  Future<bool> _handleReboot() async {
    final confirm = await _showConfirmationDialog("设备重启");
    if (!confirm) return false; // 如果用户取消，直接返回
        
    // 发送指令
    final command = [0x09];
    final bluetoothManager = BluetoothManager();
    await bluetoothManager.sendCommand(command);
    
    print("设备正在重启中..."); 
    return true;
  }
  

  Future<bool> _handleRecovery() async {
    final result = await _showConfirmationDialogPlus("恢复出厂设置");
    if (!result['confirm']) return false;
    
    final directory = await getExternalStorageDirectory();
    final fileSnid = File('${directory!.parent.path}/snid.ini');
    if (await fileSnid.exists()) {
      print("设备snid解绑成功.");    
      // 清除保存的设备信息
      final file = File('${directory.parent.path}/devConnect.txt');
      if (await file.exists()) {
        await file.delete();
      }
      await fileSnid.delete();
      print("devConnect.txt和snid.ini删除成功.");
    }
    
    // 根据开关状态发送指令
    final command = result['keepRecordings'] ? [0xE9, 0x00] : [0xE9, 0xFF];
    final bluetoothManager = BluetoothManager();
    final SendCommandResult recoveryResponse = await bluetoothManager.sendCommand(command);
    await recoveryResponse.ShowCommandFeedback(context, recoveryResponse); 
    
    print("恢复出厂设置反馈response：${recoveryResponse.response}");
    if ( recoveryResponse.response != null && recoveryResponse.response![0] == 0xE9 && recoveryResponse.response![1] == 0x01 ) {
      await Future.delayed(const Duration(milliseconds: 50)); 
      //final bluetoothManager = BluetoothManager();
      await bluetoothManager.disconnectDevice();
      //_showMessage("恢复出厂设置成功");
      print("恢复出厂设置成功");
      return true;
    }
    print("恢复出厂设置失败");
    _showMessage("恢复出厂设置失败");    
    return false;
  }
     
    
  Future<bool> _handleTa202Update(BuildContext context) async {  
    
    List<int> command = [0xE6, 0x01]; // 进入TA202的OTA  
    final BuildContext dialogContext = context;  // 保存原始上下文引用
    // 显示动态等待框  
    showDialog(  
      context: context,  
      barrierDismissible: false, // 禁止点击外部关闭对话框  
      builder: (context) => const AlertDialog(  
        title: Text('TA202固件更新', style: TextStyle(fontSize: 18)),  
        content: Column(  
          mainAxisSize: MainAxisSize.min,  
          children: [  
            CircularProgressIndicator(), // 显示加载指示器  
            SizedBox(height: 16),  
            Text('正在进行设备更新,请稍候...')  
          ],  
        ),  
      ),  
    );  
    
    await Future.delayed(const Duration(milliseconds: 200));
  
    try {  
      // 发送指令  
      final bluetoothManager = BluetoothManager();  
      final SendCommandResult nResponse = await bluetoothManager.sendCommand(command); 
      bool otaok = false;
      if (nResponse.response != null && nResponse.response![0] == 0xE6 && nResponse.response![1] == 0x01 && nResponse.response![2] == 0x01){
        print('TA202固件更新成功.');
        otaok = true;
      }else{ 
        print('TA202固件更新失败.');
      }
      // 确保在UI帧结束后执行对话框操作
      //await Future.delayed(Duration.zero);
      // 关闭加载对话框
      if (dialogContext.mounted) {
        Navigator.of(dialogContext, rootNavigator: true).pop();
      } 
      return otaok;  
    } catch (e) {  
      return false;  
    }  
  }
  
  
  Future<bool> _handleTa202UpdateSingle(BuildContext context) async {  
    final confirm = await _showConfirmationDialog("202固件更新");
    if (!confirm) return false; // 如果用户取消，直接返回
    
    List<int> command = [0xE6, 0x01]; // 进入TA202的OTA  
    final BuildContext dialogContext = context;  // 保存原始上下文引用
    // 显示动态等待框  
    showDialog(  
      context: context,  
      barrierDismissible: false, // 禁止点击外部关闭对话框  
      builder: (context) => AlertDialog(  
        title: const Text('TA202固件更新', style: TextStyle(fontSize: 18)),  
        content: Column(  
          mainAxisSize: MainAxisSize.min,  
          children: [  
            const CircularProgressIndicator(), // 显示加载指示器  
            const SizedBox(height: 16),  
            const Text('正在进行设备更新,请稍候...')  
          ],  
        ),  
      ),  
    );  
    
    await Future.delayed(const Duration(milliseconds: 200));
  
    try {  
      // 发送指令  
      final bluetoothManager = BluetoothManager();  
      final SendCommandResult nResponse = await bluetoothManager.sendCommand(command); 
      bool otaok = false;
      if (nResponse.response != null && nResponse.response![0] == 0xE6 && nResponse.response![1] == 0x01 && nResponse.response![2] == 0x01){
        print('TA202固件更新成功.');
        otaok = true;
      }else{ 
        print('TA202固件更新失败.');
      }
      
      // 关闭加载对话框
      if (dialogContext.mounted) {
        Navigator.of(dialogContext, rootNavigator: true).pop();
      }
      // 显示结果对话框
      if (dialogContext.mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          showDialog(
            context: dialogContext,
            barrierDismissible: false,
            builder: (context) => AlertDialog(
              title: Icon(
                otaok ? Icons.check_circle : Icons.error_outline,
                color: otaok ? Colors.green : Colors.red,
                size: 40,
              ),
              content: Text(
                otaok ? "TA202固件更新成功" : "TA202固件更新失败",
                textAlign: TextAlign.center, 
                style: TextStyle(fontSize: 16)
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('确定'),
                ),
              ],
            ),
          );
        });
      }
      return otaok;  
    } catch (e) {  
      // 如果发送命令或处理响应失败，关闭等待框并提示错误  
      if (dialogContext.mounted) {  
        //Navigator.of(context).pop(); // 关闭动态等待框  
        Navigator.of(dialogContext, rootNavigator: true).pop();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          showDialog(  
            context: dialogContext,  
            builder: (context) => AlertDialog(  
              title: const Icon(  
                Icons.error_outline,  
                color: Colors.red,  
                size: 48,  
              ),  
              content: Text(  
                "固件更新失败: ${e.toString()}",  
                textAlign: TextAlign.center,  
              ),  
              actions: [  
                TextButton(  
                  onPressed: () => Navigator.of(context).pop(),  
                  child: const Text('确定'),  
                ),  
              ],  
            ),  
          );  
        });
      }
      return false;  
    }  
  }
  
  
  Future<bool> _handle8711Update(BuildContext context) async {  
    
    List<int> command = [0xE6, 0x03]; // 进入8711的OTA  
    final BuildContext dialogContext = context;  // 保存原始上下文引用
    // 显示动态等待框  
    showDialog(  
      context: context,  
      barrierDismissible: false, // 禁止点击外部关闭对话框  
      builder: (context) => const AlertDialog(  
        title: Text('8711固件更新', style: TextStyle(fontSize: 18)),  
        content: Column(  
          mainAxisSize: MainAxisSize.min,  
          children: [  
            CircularProgressIndicator(), // 显示加载指示器  
            SizedBox(height: 16),  
            Text('正在进行设备更新,请稍候...')  
          ],  
        ),  
      ),  
    );  
    
    await Future.delayed(const Duration(milliseconds: 200));
  
    try {  
      // 发送指令  
      final bluetoothManager = BluetoothManager();  
      final SendCommandResult nResponse = await bluetoothManager.sendCommand(command); 
      bool otaok = false;
      if (nResponse.response != null && nResponse.response![0] == 0xE6 && nResponse.response![1] == 0x03 && nResponse.response![2] == 0x01){
        print('8711固件更新成功.');
        otaok = true;
      }else{ 
        print('8711固件更新失败.');
      }
      // 确保在UI帧结束后执行对话框操作
      //await Future.delayed(Duration.zero);
      // 关闭加载对话框
      if (dialogContext.mounted) {
        Navigator.of(dialogContext, rootNavigator: true).pop();
      }
 
      return otaok;  
    } catch (e) { 
      return false;  
    }  
  }
  

  Future<bool> _handle3085Update() async { 
    // 显示动态等待框  
    //final BuildContext dialogContext = context;  // 保存原始上下文引用
    showDialog(  
      context: context,  
      barrierDismissible: true,  
      builder: (context) => const AlertDialog(  
        title: Text('版本更新完成', style: TextStyle(fontSize: 20)),  
        content: Column(  
          mainAxisSize: MainAxisSize.min,  
          children: [  
            CircularProgressIndicator(),  
            SizedBox(height: 16),  
            Text('设备即将重启,请耐心等候.', style: TextStyle(fontSize: 14, color:  Color.fromARGB(255, 11, 49, 216),))  
          ],  
        ),  
      ),  
    );
    Future.delayed(const Duration(seconds: 2), () {  
      if (context.mounted) {  
        Navigator.of(context, rootNavigator: true).pop();  
        if (context.mounted) {  
          Navigator.of(context, rootNavigator: true).pop();  
        }
      }  
    });
    
    await Future.delayed(const Duration(milliseconds: 1000));
    List<int> command = [0xE6, 0x02];  // 进入3085的OTA
    // 发送指令
    final bluetoothManager = BluetoothManager();
    //final SendCommandResult response = 
    await bluetoothManager.sendCommand(command);
    // 处理设备响应
    //if (response.status == CommandStatus.success) {
    //  _showMessage("已更新");
    //}
    
    return true;
  }
  
  // 新增消息提示方法
  void _showMessage(String message) {
    //print("弹出确定提示");
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text("确定"),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSection({required String title, required List<Widget> children}) {
    return Container(
      margin: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: Colors.grey.withOpacity(0.2),
            spreadRadius: 1,
            blurRadius: 5,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.black54,
              ),
            ),
            const Divider(),
            ...children,
          ],
        ),
      ),
    );
  }

  
  Widget _buildInfoRow(String title, String value, {bool isVersion = false}) {
    final isUpdateAvailable = isVersion && _hasAnyUpdate; 
  
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: InkWell(
        onTap: isUpdateAvailable ? () => _handleFirmwareUpdate(context) : null,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // 标题部分（左侧）
            Text(title, style: const TextStyle(  
              fontSize: 14,  
              color: Color.fromARGB(134, 41, 40, 40),  
              fontWeight: FontWeight.normal,  
            )),
            
            // 值部分（右侧，包含感叹号和版本号）
            Row(
              children: [
                if (isUpdateAvailable)
                  const Padding(
                    padding: EdgeInsets.only(right: 4),  // 调整间距
                    child: Icon(
                      Icons.error_outline, 
                      color: Colors.red, 
                      size: 16
                    ),
                  ),
                Text(
                  value, 
                  style: TextStyle(
                    fontSize: 14,
                    color: isUpdateAvailable ? const Color.fromARGB(255, 16, 77, 126) : const Color.fromARGB(134, 41, 40, 40),
                    fontWeight: FontWeight.normal,
                    //decoration: isUpdateAvailable ? TextDecoration.underline : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
  
  
  Future<bool> showUpdateConfirmation(BuildContext context) async {
    return await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text("固件更新", style: TextStyle(fontSize: 18,),),
          //content: const Text('即将开始固件更新，请确保设备已连接电源且网络稳定。是否继续？'),
          //content: Text("检测到新版本 $_serverFirmwareVersion，是否立即更新？"),
          content: const Text("检测到新版本，是否立即更新？"),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('更新',
                style: TextStyle(color: Colors.red),
              ),
            ),
          ],
        );
      },
    ) ?? false; // 如果用户直接关闭对话框返回false
  }
  
  
  Future<void> _handleFirmwareUpdate(BuildContext context) async {
    final confirm = await showUpdateConfirmation(context);
    if (!confirm) return;
    
    try {
      await _executeOrderedUpgrade(context);  // 按顺序执行升级流程
    } catch (e) {
      if (context.mounted) {
        showDialog(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('固件升级失败'),
            content: Text(e.toString()),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(_),
                child: const Text('确定'),
              ),
            ],
          ),
        );
      }
    } finally {
      //await streamSub.cancel();
    }
  }

  
  Future<void> _executeOrderedUpgrade(BuildContext context) async {
    final modulesToUpgrade = [
      {'module': OtaModule.module8711, 'key': '8711'},
      {'module': OtaModule.module202, 'key': '202'},
      {'module': OtaModule.module3085, 'key': '3085'},
    ];
       
    // 显示全局加载指示器
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text("固件更新", style: TextStyle(fontSize: 18,),),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            ValueListenableBuilder<String>(
              valueListenable: _upgradeStatusNotifier,
              builder: (context, value, child) => Text(value),
            )
          ],
        ),
      ),
    );
    // 从server下载OTA文件到手机
    for (var item in modulesToUpgrade) {
      final moduleKey = item['key'] as String;
      if (globalOtaStatus[moduleKey]!['needUpdate']) {
        _updateStatus('准备从云端下载$moduleKey OTA文件...');
        // 下载固件文件
        await _downloadFirmware( globalOtaStatus[moduleKey]!['url'], moduleKey, );
      }
    }
    // 从手机通过蓝牙将202、8711和3085的OTA文件传输到设备
    Map<String, bool> transferResults = {};
    for (var item in modulesToUpgrade) {
      final moduleKey = item['key'] as String;
      final module = item['module'] as OtaModule;
      
      if (globalOtaStatus[moduleKey]!['needUpdate']) {
        //if(moduleKey == '8711') continue;
        currentUpgradingModule = module;
        _updateStatus('正在下载$moduleKey OTA文件到设备...'); 
        
        // 启动对应服务
        final directory = await getExternalStorageDirectory();
        final otaFile = File('${directory!.parent.path}/ota_$moduleKey.bin');
        
        if (!await otaFile.exists()) {
          //if (context.mounted) Navigator.of(context).pop();
          //throw Exception('OTA文件不存在');
          transferResults[moduleKey] = false;
          continue;
        }
        // 通过蓝牙传输
        final bluetoothManager = BluetoothManager();
        bool transferSuccess = await bluetoothManager.sendOtaFileOverBluetooth(moduleKey, otaFile, context);
        transferResults[moduleKey] = transferSuccess;
  
        // 清理临时文件
        if (await otaFile.exists()) {
          await otaFile.delete();
        }
        
        if (transferSuccess) {
          debugPrint('[OTA Status] 下载$moduleKey OTA文件到设备完成.');
        } else {
          debugPrint('[OTA Status] $moduleKey OTA文件传输失败.');
        }
      }
    }
    // 进入设备的OTA流程
    bool otaSuccess = false;
    bool contextOpen = true;
    for (var item in modulesToUpgrade) {
      final moduleKey = item['key'] as String;
      
      // 检查该模块是否需要升级且文件传输成功
      if (globalOtaStatus[moduleKey]!['needUpdate'] && transferResults[moduleKey] == true) {
        _updateStatus('正在执行$moduleKey设备升级...');
        switch(moduleKey) {
          case '8711':
            if (context.mounted && contextOpen) Navigator.of(context).pop(); 
            otaSuccess = await _handle8711Update(context);
            contextOpen = false;
            break;
          case '202':
            if (context.mounted && contextOpen) Navigator.of(context).pop(); 
            otaSuccess = await _handleTa202Update(context);
            contextOpen = false;
            break;
          case '3085':
            if (context.mounted && contextOpen) Navigator.of(context).pop(); 
            await _handle3085Update();
            //break;
            return;
        }
        debugPrint('$moduleKey设备升级完成.');
      }else {
        if (globalOtaStatus[moduleKey]!['needUpdate'] &&  transferResults[moduleKey] == false) {
          debugPrint('跳过$moduleKey升级，因为文件传输失败');
          _updateStatus('下载$moduleKey OTA文件到设备失败.');
          otaSuccess = false;
        }
      }
    }
    if (context.mounted) Navigator.of(context).pop();
    //if(okflag == 0){
    if (context.mounted) {
      showDialog(  
          context: context,  
          builder: (context) => AlertDialog(  
            title: Icon(  
              otaSuccess ? Icons.check_circle : Icons.error_outline,
              color: otaSuccess ? Colors.green : Colors.red,
              size: 40,  
            ),  
            content: Text(  
              otaSuccess ? "固件更新成功" : "固件更新失败",   
              textAlign: TextAlign.center,  
              style: const TextStyle(fontSize: 16)
            ),  
            actions: [  
              TextButton(  
                onPressed: () => Navigator.of(context).pop(),  
                child: const Text('确定'),  
              ),  
            ],  
          ),  
      );
    }
  }
    
  // 状态更新通知器
  final ValueNotifier<String> _upgradeStatusNotifier = ValueNotifier('初始化升级环境...');
  
  void _updateStatus(String message) {
    _upgradeStatusNotifier.value = message;
    debugPrint('[OTA Status] $message');
  }
  
  // 文件下载方法
  Future<String> _downloadFirmware(String url, String module) async {
    try {
      _updateStatus('开始从云端下载$module固件...');
      final response = await http.get(Uri.parse(url));
      //print("下载$module固件response:${response.body}");
      if (response.statusCode == 200) {
        final directory = await getExternalStorageDirectory();
        final file = File('${directory!.parent.path}/ota_$module.bin');
        await file.writeAsBytes(response.bodyBytes);
        print('从云端下载$module固件success: $file');
        
        //final expectedHash = "预设的MD5值";
        //final actualHash = md5.convert(response.bodyBytes).toString();
        //if (actualHash != expectedHash) {
        //  throw Exception("固件校验失败");
        //}
        
        return file.path;
      }
      throw Exception('从云端下载$module固件反馈错误: HTTP ${response.statusCode}');
    } catch (e) {
      throw Exception('从云端下载$module固件失败: ${e.toString()}');
    }
  }

  
  Widget _buildClickableTile({  
    required BuildContext context,  
    required String title,  
    required String fileName,  
  }) {  
    return Column(  
      crossAxisAlignment: CrossAxisAlignment.start,  
      children: [  
        InkWell(  
          onTap: () {  
            Navigator.push(  
              context,  
              MaterialPageRoute(  
                builder: (context) => TextContentScreen(fileName: fileName),  
              ),  
            );  
          },  
          child: Padding(  
            padding: const EdgeInsets.symmetric(vertical: 6.0),  
            child: Row(  
              mainAxisAlignment: MainAxisAlignment.spaceBetween,  
              children: [  
                Text(  
                  title,  
                  style: const TextStyle(fontSize: 14, color: Color.fromARGB(134, 41, 40, 40),fontWeight: FontWeight.normal),  
                ),  
                const Icon(Icons.arrow_forward_ios, size: 14, color: Colors.grey),  
              ],  
            ),  
          ),  
        ),  
      ],  
    );  
  }  
  
}

class TextContentScreen extends StatelessWidget {  
  final String fileName;  

  const TextContentScreen({super.key, required this.fileName});  

  @override  
  Widget build(BuildContext context) {  
    return Scaffold(  
      appBar: AppBar(  
        title: Text(fileName),  
        backgroundColor: const Color.fromARGB(255, 108, 172, 172),  
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios),
          onPressed: () => Navigator.pop(context),
        ),
      ),  
      body: Padding(  
        padding: const EdgeInsets.all(16.0),  
        child: FutureBuilder<String>(  
          future: _loadFileContent(context, fileName),   
          builder: (context, snapshot) {  
            if (snapshot.connectionState == ConnectionState.waiting) {  
              return const Center(child: CircularProgressIndicator());  
            } else if (snapshot.hasError) {  
              return const Center(child: Text('加载文件内容失败'));  
            } else {  
              return Text(  
                snapshot.data ?? '',  
                style: const TextStyle(fontSize: 16),  
              );  
            }  
          },  
        ),  
      ),  
    );  
  }  
  
  Future<String> _loadFileContent(BuildContext context, String fileName) async {  
    try {  
      return await DefaultAssetBundle.of(context).loadString('assets/texts/$fileName');  
    } catch (e) {  
      return '文件 $fileName 不存在或无法加载';  
    }  
  }  
}