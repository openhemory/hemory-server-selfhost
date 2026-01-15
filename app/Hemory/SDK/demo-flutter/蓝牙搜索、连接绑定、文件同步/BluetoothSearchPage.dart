import 'package:flutter/material.dart';  
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';  
import 'dart:async';
import 'BluetoothManager.dart'; // 引入蓝牙管理模块
import 'globals.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
//import 'dart:typed_data';

class BluetoothSearchPage extends StatefulWidget {  
  final DiscoveredDevice? connectedDevice;
  final Function(DiscoveredDevice?) onDeviceConnected; // 添加回调,修改为可空类型
  final FlutterReactiveBle ble; // 添加蓝牙管理的实例  

  const BluetoothSearchPage({  
    super.key,  
    this.connectedDevice,  
    required this.onDeviceConnected,  
    required this.ble, // 通过构造函数传入  
  }); 

  @override  
  _BluetoothSearchPageState createState() => _BluetoothSearchPageState();  
}  

class _BluetoothSearchPageState extends State<BluetoothSearchPage> {  
  //FlutterReactiveBle get _ble => widget.ble;   
  final BluetoothManager _bluetoothManager = BluetoothManager(); // 使用单例蓝牙管理器 
  // 添加一个 StreamSubscription 类型的字段来管理扫描订阅  
  StreamSubscription<DiscoveredDevice>? _scanSubscription; 
  StreamSubscription<ConnectionStateUpdate>? connectionSubscription;
  bool _isSnackbarVisible = false; // 用于跟踪对话框是否可见

  // 用于存储扫描到的设备  
  List<DiscoveredDevice> devicesList = [];  
  bool isScanning = false; 
  // 当前连接的设备  
  DiscoveredDevice? connectedDevice;

  @override  
  void initState() {  
    super.initState();  

    // 初始化时，如果已经有连接的蓝牙设备，直接添加到设备列表  
    if (widget.connectedDevice != null && !devicesList.any((d) => d.id == widget.connectedDevice!.id)) {  
      connectedDevice = widget.connectedDevice;
      devicesList.add(widget.connectedDevice!); 
    }
   
  }

  // UUIDs for the target service and characteristics  
  final Uuid targetServiceUuid = Uuid.parse("6e400001-b5a3-f393-e0a9-e50e24dcca9e");  
  final Uuid commandCharacteristicUuid = Uuid.parse("6e400003-b5a3-f393-e0a9-e50e24dcca9e");  
  final Uuid responseCharacteristicUuid = Uuid.parse("6e400002-b5a3-f393-e0a9-e50e24dcca9e");  
  final Uuid audioCharacteristicUuid = Uuid.parse("6e400004-b5a3-f393-e0a9-e50e24dcca9e");  

  @override  
  void dispose() {  
    _scanSubscription?.cancel(); // 停止扫描  
    connectionSubscription?.cancel(); // 停止连接监听  
    super.dispose();  
  }  

  // 开始扫描蓝牙设备  
  void startScan() async { 
    // 检查权限  
    bool permissionsGranted = await _bluetoothManager.requestPermissions();  
    if (!permissionsGranted) {  
      _showSnackbar("未授予必要权限，无法扫描设备");  
      return;  
    }
    setState(() {  
      isScanning = true;  
      devicesList.clear(); // 清空之前的扫描结果  
      if (connectedDevice != null && !devicesList.any((d) => d.id == connectedDevice!.id)) {  
        devicesList.add(connectedDevice!); // 保留已连接设备  
      } 
    }); 
    // 开始扫描设备  
    try {  
      _scanSubscription = widget.ble.scanForDevices(withServices: []).listen((device) {  
               
        if (device.name.startsWith("AI Note") || device.name.startsWith("GJ_AI_MIC") || device.name.startsWith("AI_MIC_RL301") || device.name.startsWith("AI_MIC_RL300") || device.name.startsWith("ARP300") || device.name.startsWith("ARP301")) {  
          // 检查Manufacturer Data中的clientID
          if (_checkManufacturerData(device)) {
            if (!devicesList.any((d) => d.id == device.id)) {  
              setState(() {  
                devicesList.add(device); 
              });  
            }  
          }else{
            print("设备 ${device.name} 的Manufacturer Data验证失败");
          }
        }
      }, onError: (error) {  
        print("扫描过程中出错: $error");  
        setState(() {  
          isScanning = false;  
        });  
        _showSnackbar("扫描出错: $error");  
      }, onDone: () {  
        print("扫描完成");  
        setState(() {  
          isScanning = false;  
        });  
      });  
    } catch (e) {  
      print("启动扫描设备出错: $e");  
      _showSnackbar("扫描启动失败: $e");  
    }  
  }  

  void stopScan() {  
    _scanSubscription?.cancel(); // 取消扫描订阅  
    setState(() {  
      isScanning = false; // 更新状态  
    });  
  }  
  
  // 新增方法：保存设备类型到文件
  Future<void> _saveDeviceTypeToFile() async {
    try {
      final directory = await getExternalStorageDirectory();
      final file = File('${directory!.parent.path}/devType.txt');
      await file.writeAsString(globalDeviceType, mode: FileMode.write);  // 覆盖模式
      print("设备类型已保存到文件: ${file.path}");
    } catch (e) {
      print("保存设备类型失败: $e");
      _showSnackbar("保存设备类型失败");
    }
  }
  
  
  // 连接到所选设备  
  Future<void> connectToDevice(DiscoveredDevice device) async {  
    stopScan(); // 优先停止扫描  
    try {  
      await _bluetoothManager.connectDevice(device); // 调用全局蓝牙管理器连接设备  
      widget.onDeviceConnected(device); // 回调通知调用者设备已连接  
      
      if (device.name.startsWith("AI_MIC_RL301") || device.name.startsWith("ARP301")) {  
        print("global device type = 1, ARP301");
        globalDeviceType = 'ARP301'; // 卡片型号  
      } else if (device.name.startsWith("AI_MIC_RL300") || device.name.startsWith("ARP300")) {  
        print("global device type = 2, ARP300");
        globalDeviceType = 'ARP300'; // 胶囊型号  
      }  
      
      // 保存到文件
      await _saveDeviceTypeToFile();  // 注意这里添加了await
      
      //_showSnackbar("设备连接成功: ${device.name}");  
      _showSnackbar("蓝牙设备连接成功.");  
      setState(() {  
        // 更新状态 
        connectedDevice = device; 
      }); 
    } catch (e) {  
      print("连接蓝牙设备时出错: $e");  
      _showSnackbar("连接失败: $e");  
    }  
  }  

  // 断开设备连接  
  Future<void> disconnectDevice() async {  
    try {  
      await _bluetoothManager.disconnectDevice();  
      widget.onDeviceConnected(null); // 回调通知调用者设备已断开  
      setState(() {  
       connectedDevice = null;  
      });
      _showSnackbar("设备已断开连接");  
    } catch (e) {  
      print("断开设备连接时出错: $e");  
      _showSnackbar("断开连接失败: $e");  
    }  
  }  


  void _showSnackbar(String message) {  
    if(_isSnackbarVisible){
      Navigator.of(context).pop(); // 关闭之前的对话框
    }
    _isSnackbarVisible = true;
    showDialog(  
      context: context,  
      builder: (context) {  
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

  // 构建设备列表  
  Widget _buildDeviceList() {  
    return ListView(  
      children: devicesList.map((device) {  
        return Card(  
          child: ListTile(  
            leading: Icon(  
              connectedDevice?.id == device.id  
                  ? Icons.bluetooth_connected  
                  : Icons.bluetooth,  
              color: connectedDevice?.id == device.id ? Colors.green : Colors.grey,  
            ),  
            title: Text(device.name),  
            subtitle: Text("MAC: ${device.id} | RSSI: ${device.rssi}"), 
            onTap: () {  
              if (connectedDevice != null && connectedDevice?.id == device.id) {  
                // 如果当前设备已连接，弹出确认对话框  
                showDialog(  
                  context: context,  
                  builder: (BuildContext context) {  
                    return AlertDialog(  
                      title: const Text("断开连接"),  
                      content: const Text("当前设备已连接，是否要断开连接？"),  
                      actions: <Widget>[  
                        TextButton(  
                          style: TextButton.styleFrom(  
                            backgroundColor: const Color.fromARGB(255, 238, 235, 235), // 设置底色  
                          ),
                          onPressed: () {  
                            Navigator.of(context).pop(); // 关闭对话框  
                          },  
                          child: const Text("否"),  
                        ),  
                        TextButton(  
                          style: TextButton.styleFrom(  
                            backgroundColor: const Color.fromARGB(255, 235, 245, 245),   
                          ),
                          onPressed: () {  
                            Navigator.of(context).pop(); // 关闭对话框  
                            disconnectDevice();
                          },  
                          child: const Text("是"),  
                        ),  
                      ],  
                    );  
                  },  
                );  
              } else {  
                // 如果未连接设备，则直接连接  
                connectToDevice(device);  
              }  
            },  
          ),  
        );  
      }).toList(),  
    );  
  }  

  @override  
  Widget build(BuildContext context) {  
    return Scaffold(  
      appBar: AppBar(  
        title: const Text("蓝牙搜索和连接"),  
        backgroundColor: const Color.fromARGB(255, 108, 172, 172), 
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios),
          onPressed: () => Navigator.pop(context),
        ), 
      ),  
      body: Column(  
        children: [  
          if (isScanning)  
            const LinearProgressIndicator(), // 显示扫描进度  
          Expanded(  
            child: devicesList.isEmpty && !isScanning  
                ? const Center(  
                    child: Text("未找到设备，请尝试搜索", style: TextStyle(color: Colors.grey)))  
                : _buildDeviceList(),  
          ),  
        ],  
      ),  
      floatingActionButton: FloatingActionButton(  
        onPressed: isScanning ? stopScan : startScan, // 禁用按钮时防止重复扫描  
        backgroundColor: isScanning ? Colors.grey : const Color.fromARGB(255, 146, 208, 212),  
        child: Icon(isScanning ? Icons.stop : Icons.search),  
      ),  
    );  
  }  
  
  
  // clientID检查方法
  bool _checkManufacturerData(DiscoveredDevice device) {
    try {
      final manufacturerData = device.manufacturerData;
      if (manufacturerData.isEmpty) {
        print("设备 ${device.name} 没有Manufacturer Data");
        return true; //false;
      }
      
      print("设备 ${device.name} 的Manufacturer Data: ${manufacturerData.toString()}");
      
      // 检查数据长度是否足够 (clientID 8 bytes + SN码 16 bytes = 24 bytes)
      if (manufacturerData.length < 24) {
        print("Manufacturer Data长度不足: ${manufacturerData.length} bytes");
        return true; //false;
      }
      
      // 提取前8个字节作为clientID
      final clientIdBytes = manufacturerData.sublist(0, 8);
      
      // 将字节转换为字符串进行比较
      final clientId = String.fromCharCodes(clientIdBytes);
      print("提取的clientID: $clientId");
      
      // 检查clientID是否匹配
      if (clientId == "dNCPdSgm") {
        // 提取SN码（接下来的16个字节）
        final snBytes = manufacturerData.sublist(8, 24);
        final snCode = String.fromCharCodes(snBytes);
        print("设备SN码: $snCode");
        
        return true;
      } else {
        print("clientID不匹配: $clientId");
        return true; //false;
      }
    } catch (e) {
      print("解析Manufacturer Data时出错: $e");
      return true; //false;
    }
  }
  
}