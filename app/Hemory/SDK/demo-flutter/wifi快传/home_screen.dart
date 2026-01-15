import 'package:flutter/material.dart';  
import 'package:intl/intl.dart';  
import 'dart:io';  
import 'package:path_provider/path_provider.dart'; 
import 'recording_detail_screen.dart'; 
import 'globals.dart';
import 'recording_service.dart'; // 导入全局服务类
import 'recording_dialog.dart';
import 'main.dart';
import 'dart:math';
import 'BluetoothManager.dart';
import 'SendCommandResult.dart';
import 'dart:async'; 
import 'wifi_manager.dart';


class HomeScreen extends StatefulWidget { 
  const HomeScreen({super.key}); 

  @override  
  HomeScreenState createState() => HomeScreenState();  
}  

class HomeScreenState extends State<HomeScreen> {  
  //List<Map<String, dynamic>> recordings = []; // 录音列表  
  bool isRecording = false; // 是否正在录音  
  //bool isBluetoothConnected = false; // 蓝牙连接状态  
  final DateFormat dateFormat = DateFormat('yyyy-MM-dd HH:mm:ss');  
  late Directory infoDirectory; // info 子目录  
  late Directory pcmDirectory; // pcm 子目录 

  bool _isConnecting = false;  // wifi 正在连接的标记
  
  Set<int> selectedIndexes = {};  // 用于保存被选中的卡片索引 
  bool isEditMode = false; // 控制是否处于编辑模式
  // 定义一个新的状态变量来存储卡片的偏移量  
  //double cardOffsetValue = 0.0; // 当前卡片的偏移量 
  Map<int, double> cardOffsets = {}; // 用于存储每个卡片的偏移量
  int? touchedCardIndex; // 当前触摸卡片的索引，默认为 null 
  
  final WiFiManager _wifiManager = WiFiManager();
  
  //late VoidCallback _uploadListener;

  // 修改监听器声明
  late final UploadManager _uploadManager;

  void _uploadListener() {
    if (mounted) setState(() {});
  }

  @override  
  void initState() {  
    super.initState();  
    _uploadManager = UploadManager();
   
    _uploadManager.addListener(_uploadListener);
    
    _initializeDirectories(); // 初始化目录     
    // 监听蓝牙连接状态变化，触发文件列表读取
    BluetoothManager().addConnectionListener((connected) {
      //if (connected) { _loadAndUploadFiles(); }
    });
    
    // 初始化WiFi命令监听
    //WidgetsBinding.instance.addPostFrameCallback((_) {
    //  BluetoothManager().initializeWiFiCommandListener();
    //});
  }  
  
  @override
  void dispose() {
    //_wifiManager.disconnect();
    _uploadManager.removeListener(_uploadListener);
    super.dispose();
  }
  
  
  // 初始化 info 和 pcm 目录  
  Future<void> _initializeDirectories() async {  
    final directory = await getExternalStorageDirectory();  
    infoDirectory = Directory('${directory!.parent.path}/info');  
    pcmDirectory = Directory('${directory.parent.path}/pcm');  
  
    // 确保 info 和 pcm 目录存在  
    if (!await infoDirectory.exists()) {  
      await infoDirectory.create(recursive: true);  
    }  
    if (!await pcmDirectory.exists()) {  
      await pcmDirectory.create(recursive: true);  
    }  
  
    // 获取 .ini 文件并按文件名排序  
    final iniFiles = infoDirectory  
        .listSync()  
        .where((file) => file.path.endsWith('.ini'))  
        .toList()  
      ..sort((a, b) {  
        String fileNameA = a.path.split('/').last; // 提取文件名  
        String fileNameB = b.path.split('/').last;  
        return fileNameA.compareTo(fileNameB); // 按文件名字典排序（升序）  
      });  
  
    // 解析 .ini 文件内容并加载到录音信息列表中  
    List<Map<String, dynamic>> loadedRecordings = [];   
    for (var file in iniFiles) {  
      final content = await File(file.path).readAsString();  
      Map<String, dynamic> recordingInfo = _parseIniFile(content);  
      loadedRecordings.add(recordingInfo);  
    }   
    // 更新全局 RecordingService 的 recordings 列表  
    RecordingService().recordings = loadedRecordings; 
    // 加载已有录音到 UI  
    _loadRecordings();  
  } 
  
  // 从信息目录加载已有录音  
  Future<void> _loadRecordings() async {  
    setState(() {  
      // 从全局服务类中加载录音列表  
      RecordingService().recordings = RecordingService().recordings;  
    });    
  }  

  // 解析 ini 文件内容  
  Map<String, dynamic> _parseIniFile(String content) {  
    final lines = content.split('\n');  
    Map<String, dynamic> recordingInfo = {};  
    for (var line in lines) {  
      final parts = line.split('=');  
      if (parts.length == 2) {  
        //recordingInfo[parts[0].trim()] = parts[1].trim();  
        String key = parts[0].trim();  
        String value = parts[1].trim();  
        
        // 根据 key 类型转换 Boolean  
        if (key == 'isTranscribed' || key == 'isSummarized' || key == 'isMindMapped' || key == 'isUnread') {  
          recordingInfo[key] = value.toLowerCase() == 'true'; // 转为 bool 类型  
        } else {  
          recordingInfo[key] = value; // 处理其他类型  
        }  
      }  
    }  
    return recordingInfo;  
  } 

  
  Future<void> updateIniFileParameter(String? devfilePath, String? appfilePath, String parameter, String newValue) async {  
    //String iniFilePath = '${infoDirectory.path}/${createdAt.replaceAll(':', '_')}.ini'; // 获取对应的 ini 文件名  
    final str1 = parseDateTimeFromPaths(devfilePath: devfilePath, appfilePath: appfilePath );
    String iniFilePath = '${infoDirectory.path}/${str1.replaceAll(':', '_')}.ini'; // 获取对应的 ini 文件名  
    File iniFile = File(iniFilePath);  
    
    // 读取 ini 文件内容  
    String iniContent = await iniFile.readAsString();  
    
    // 替换指定参数行  
    iniContent = iniContent.split('\n').map((line) {  
      if (line.startsWith('$parameter=')) {  
        return '$parameter=$newValue'; // 更新指定参数行  
      }  
      return line;  
    }).join('\n');  
    
    // 保存更新后的内容  
    await iniFile.writeAsString(iniContent);  
  }

  // 构建录音卡片  
  Widget _buildRecordingCard(Map<String, dynamic> recording, int index) {  
    bool isSelected = selectedIndexes.contains(index); // 检查当前卡片是否被选中
    //double cardOffset = cardOffsetValue;
    double cardOffset = cardOffsets[index] ?? 0.0; // 获取当前卡片的偏移量，默认为 0
    bool isTouched = (touchedCardIndex == index); // 判断当前卡片是否是触摸触发的卡片
    
    return GestureDetector(  
      onHorizontalDragStart: (_) {  
        // 开始拖动时，记录触摸的卡片索引  
        setState(() {  
          touchedCardIndex = index;  
        });  
      },  
      onHorizontalDragUpdate: isTouched ? (details) {  
        // 更新卡片的偏移量  
        setState(() {  
          //cardOffsetValue = /*cardOffset + */details.delta.dx; // 根据手指滑动的距离更新偏移量  
          cardOffsets[index] = cardOffset + details.delta.dx;
        });  
      }: null, // 非选中状态不响应滑动  
      onHorizontalDragEnd: (details) {  
        // 捕获左右滑动手势进入编辑模式  
        if (isTouched && cardOffset.abs() > 10) { // 自定义滑动阈值 
          if (!isEditMode) {  
            setState(() {  
              isEditMode = true; 
              globalHomeScreenEditState = true; 
              // 更新全局编辑状态
              globalHomeScreenEditNotifier.value = true;
              print("已经进入card编辑状态.");
              selectedIndexes.add(index); // 自动选中当前滑动的卡片  
            });  
          } 
        } 
        setState(() {  
          //cardOffsetValue = 0.0; // 重置偏移量 
          cardOffsets[index] = 0.0;
          touchedCardIndex = null; // 释放触摸的卡片索引
        });
      },  
    
    onTap: () async {  
      if (isEditMode) {  
        // 编辑模式下, 切换选中状态  
        setState(() {  
          if (isSelected) {  
            selectedIndexes.remove(index);  
            print("删除选中状态, index[$index].");
          } else {  
            selectedIndexes.add(index);  
            print("添加选中状态, index[$index].");
          }  
        });  
      } else {
      // 检查录音的标题是否等于 globalRecordingTitle  
      if (recording['title'] == globalRecordingTitle) {  
        // 获取 MyHomePageState 的实例  
        final myHomePageState = homePageKey.currentState;
        if (myHomePageState == null) {  
          print('Error: MyHomePageState is null');  
          return; // 或者进行其他错误处理  
        }  
        // 弹出 RecordingDialog 对话框  
        showDialog(  
          context: context,  
          barrierDismissible: false, // 禁止点击背景关闭对话框  
          builder: (BuildContext context) {  
            return RecordingDialog(  
              recording: recording,   
              onStopRecording: myHomePageState.stopRecordingFunc, // 必须提供停止录音的回调函数  
            );  
          },  
        );   
      } else { 
        // 点击 item 跳转至详情页，等待详情页返回可能的数据更新  
        await Navigator.push(  
          context,  
          MaterialPageRoute(  
            builder: (context) => RecordingDetailScreen(  
              recording: recording,  
              //iniFilePath: '${infoDirectory.path}/${recording['createdAt'].replaceAll(':', '_')}.ini',  
              iniFilePath: getIniFilePath(recording['devfilePath'], recording['appfilePath']),
              onTranscriptionComplete: (String transcribedText) async {  
                // 更新录音状态为已转录  
                setState(() {  
                  recording['isTranscribed'] = true;  
                });  
                // 更新 ini 文件中的状态  
                await updateIniFileParameter(  
                  recording['devfilePath'],  
                  recording['appfilePath'], 
                  'isTranscribed',   
                  'true',  
                );  
                // 加载最新的录音数据（可选，确保同步）  
                await _loadRecordings();  
              },
            
            ),  
          ),  
        ); 
        await _loadRecordings(); 
      }
      }
    }, 
    child: Transform.translate(  
      offset: Offset(cardOffset, 0), // 应用当前的偏移量
      child: Card(  
      color: Colors.white, // 设置卡片背景颜色为白色 
      margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 10),  
      child: Stack(  
        children: [  
          ListTile(  
            title: Text(  
              recording['title'],  
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.black),  
            ),  
            subtitle: Column(  
              crossAxisAlignment: CrossAxisAlignment.start,  
              children: [  
                const SizedBox(height: 4),
                Row(  
                  children: [  
                    const Icon(Icons.calendar_month_outlined, size: 14,  color: Colors.grey),  
                    const SizedBox(width: 4),  
                    Text(recording['createdAt'],style: const TextStyle(color: Colors.grey, fontSize: 10,)),  
                    const SizedBox(width: 16), 
                    if (recording['title'] != globalRecordingTitle) ...[
                      const Icon(Icons.query_builder_outlined, size: 14, color: Colors.grey),  
                      const SizedBox(width: 4),  
                      Text(recording['duration'],style: const TextStyle(color: Colors.grey, fontSize: 10,)), 
                    ],
                  ],  
                ),  
                const SizedBox(height: 4),  
                Row(  
                  children: [  
                    Container(  
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),  
                      decoration: BoxDecoration(  
                        color: const Color.fromARGB(255, 236, 236, 236), // 浅灰色背景  
                        borderRadius: BorderRadius.circular(12),  
                      ),  
                      child: Text(recording['source'],style: const TextStyle(color: Color.fromARGB(255, 145, 145, 145), fontSize: 10,)), // 显示 "NOTE"  
                    ),  
                    const SizedBox(width: 10),  
                    //if (recording['fileLocation1'].isNotEmpty) Text(recording['fileLocation1'],style: TextStyle(color: const Color.fromARGB(255, 115, 164, 236))), 
                    if (recording['fileLocation1'].isNotEmpty) Container(  // 使用 Container 包裹 fileLocation1  
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),  
                      decoration: BoxDecoration(  
                        color: const Color.fromARGB(255, 236, 236, 236), // 浅灰色背景  
                        borderRadius: BorderRadius.circular(12),  
                      ),  
                      child: Text(recording['fileLocation1'], style: const TextStyle(color: Color.fromARGB(255, 145, 145, 145), fontSize: 10,)),  
                      
                    ),  
                    if (recording['fileLocation1'].isNotEmpty) const SizedBox(width: 10),  
                  
                    //if (recording['fileLocation2'].isNotEmpty) Text(recording['fileLocation2'],style: TextStyle(color: const Color.fromARGB(255, 115, 164, 236))),  
                    if (recording['fileLocation2'].isNotEmpty) Container(  // 使用 Container 包裹 fileLocation2  
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),  
                      decoration: BoxDecoration(  
                        color: const Color.fromARGB(255, 236, 236, 236), // 浅灰色背景 
                        borderRadius: BorderRadius.circular(12),  
                      ),  
                      child: Text(recording['fileLocation2'], style: const TextStyle(color: Color.fromARGB(255, 145, 145, 145), fontSize: 10,)),  
                    ),
                    if (recording['fileLocation2'].isNotEmpty) const SizedBox(width: 10),  
                  
                    if (recording['isTranscribed']) const Icon(Icons.edit_outlined, size: 14, color: Color.fromARGB(255, 145, 145, 145)),  
                    if (recording['isTranscribed']) const SizedBox(width: 10),
                    if (recording['isSummarized']) const Icon(Icons.wysiwyg, size: 14, color: Color.fromARGB(255, 145, 145, 145)),  
                  ],  
                ),  
              ],  
            ),  
          ),  
          // 红点  
          if (recording['isUnread'])   
            Positioned(  
              right: 8,  
              top: 8,  
              child: Container(  
                width: 8, // 缩小为原来的一半  
                height: 8,  
                decoration: const BoxDecoration(  
                  shape: BoxShape.circle,  
                  color: Colors.red, // 红色  
                ),  
              ),  
            ),  
          // 动态录音效果  
          if (recording['title'] == globalRecordingTitle)  
            const Positioned(  
                right: 14,  
                bottom: 14, 
                child: RecordingWaveAnimation(), // 使用动态波浪动画 
              ), 
              
          if (isEditMode == true)
            // 显示右侧小圆标识  
            Positioned(  
              right: 10,
              top: 28, // 设置为垂直居中  
              child: Align( // 通过Align实现自适应居中
              alignment: Alignment.centerRight,
              child: Container(  
                width: 18,  
                height: 18,  
                decoration: BoxDecoration(  
                  shape: BoxShape.circle,  
                  color: isSelected ? Colors.blue : Colors.grey[300], // 选中显示蓝色背景  
                ),  
                child: isSelected  
                  ? const Icon(Icons.check, color: Colors.white, size: 12)  
                  : const SizedBox.shrink(), // 未选中显示空状态  
              ),  
            ), 
            ),
          ], 
        ), 
      ),  
      ),
    );  
  }
  
  @override  
  Widget build(BuildContext context) {  
    return Scaffold(  
      appBar: isEditMode  
        ? AppBar(  
            title: Text(
              '已选择 (${selectedIndexes.length})',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color.fromARGB(255, 120, 120, 120)),
            ), 
          )  
        : null, // 非编辑模式不显示顶部栏   
      
      body: Stack(  
        children: [  
          Column(  
            children: [  
              // 添加上传进度条到列表顶部
              _buildUploadProgress(context),
              const SizedBox(height: 10),  
              Expanded(  
                child: Container(  
                  color: const Color.fromARGB(255, 241, 237, 237), // 设置背景颜色为浅灰色  
                  child: ListView.builder(  
                    itemCount: RecordingService().recordings.length, // recordings.length,  
                    itemBuilder: (context, index) {  
                      return _buildRecordingCard(  
                        RecordingService().recordings.reversed.toList()[index], index);  
                    },  
                  ),  
                ),  
              ),  
            ],  
          ),  
          // 悬浮操作栏  
          if (isEditMode) _buildBottomBar(),  
        ],  
      ),
      
    );  
  }  
  
  
  Widget _buildBottomBar() {  
    // 定义按钮内容组件  
    Widget buildActionButton(IconData icon, String label, Color color, VoidCallback onPressed) {  
      return GestureDetector(  
        onTap: onPressed,  
        child: Column(  
          mainAxisSize: MainAxisSize.min,  
          children: [  
            Icon(icon, color: color, size: 20),  
            const SizedBox(height: 4),  
            Text(  
              label,  
              style: TextStyle(  
                color: color,  
                fontSize: 12,  
                fontWeight: FontWeight.w500,  
              ),  
            ),  
          ],  
        ),  
      );  
    } 
    
    // 根据 selectedIndexes.length 动态设置按钮颜色
    Color getRenameColor() {
      return selectedIndexes.length == 1 ? Colors.white : Colors.grey[400]!;
    }
    
    Color getMoveColor() {
      return selectedIndexes.isEmpty || selectedIndexes.isNotEmpty ? Colors.grey[400]! : Colors.white;
    }
    
    Color getDeleteColor() {
      return selectedIndexes.isNotEmpty ? Colors.red : Colors.grey[400]!;
    }
    
    Color getCancelColor() {
      return Colors.white;
    } 
  
    return Positioned(  
      bottom: 30, // 与底部保持 30 的距离  
      left: 24, // 左侧间距  
      right: 24, // 右侧间距  
      child: Container(  
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),  
        decoration: BoxDecoration(  
          color: const Color.fromARGB(255, 132, 132, 132), // 白色背景  
          borderRadius: BorderRadius.circular(30), // 椭圆形  
          boxShadow: [  
            BoxShadow(  
              color: Colors.black.withOpacity(0.2),  
              blurRadius: 10,  
              offset: const Offset(0, 4),  
            ),  
          ],  
        ),  
        child: Row(  
          mainAxisAlignment: MainAxisAlignment.spaceAround,  
          children: [  
            // 重命名按钮  
            buildActionButton(  
              Icons.edit_note_outlined,  
              '重命名',  
              getRenameColor(), // 动态颜色  
              () => _handleRename() , 
            ),  
  
            // 移动按钮  
            buildActionButton(  
              Icons.drive_file_move_outlined,  
              '移动',  
              getMoveColor(), // 动态颜色 
              () => _handleMove(), 
            ),  
  
            // 删除按钮  
            buildActionButton(  
              Icons.delete_outlined,  
              '删除',  
              getDeleteColor(), // 动态颜色
              () => _handleDelete(), 
            ),  
  
            // 取消按钮  
            buildActionButton(  
              Icons.cancel_outlined,  
              '退出',  
              getCancelColor(), // 白色
              () => _cancelEditMode(),  
            ),  
          ],  
        ),  
      ),  
    );  
  }

  // 退出编辑模式方法
  void _cancelEditMode() {
    setState(() {
      isEditMode = false;
      selectedIndexes.clear();
      globalHomeScreenEditState = false;
      // 更新全局编辑状态
      globalHomeScreenEditNotifier.value = false;
    });
  }
  
  void  _handleRename(){
    if(selectedIndexes.length == 1){
      _showRenameDialog(); 
    }
  }
  
  void _showRenameDialog() {
    // 获取当前选中卡片的 title
    final selectedIndex = selectedIndexes.first;    
    //final currentTitle = RecordingService().recordings[selectedIndex]['title'];
    final currentTitle = RecordingService().recordings.reversed.toList()[selectedIndex]['title'];
  
    // 弹出编辑框
    showDialog(
      context: context,
      builder: (BuildContext context) {
        final TextEditingController controller = TextEditingController(text: currentTitle);
        final double dialogWidth = MediaQuery.of(context).size.width - 20; // 屏幕宽度减去两边的空白区域
  
        return AlertDialog(
          title: const Text('编辑文件名', 
            style: TextStyle(  fontSize: 18, fontWeight: FontWeight.w500, ),
          ),
          content: SizedBox(  
            width: dialogWidth, // 设置对话框的宽度为屏幕宽度减去40  
            child: TextField(  
              controller: controller,  
              decoration: const InputDecoration(  
                hintText: '请输入文件名',  
                border: OutlineInputBorder(),  
              ),  
            ),  
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(); // 关闭弹窗
              },
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                // 保存编辑后的文件名
                final newTitle = controller.text.trim();
                if (newTitle.isNotEmpty) {
                  _updateRecordingTitle(selectedIndex, newTitle);
                }
                Navigator.of(context).pop(); // 关闭弹窗
              },
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
  }
  
  void _updateRecordingTitle(int index, String newTitle) {
    setState(() {
      // 更新录音卡片的 title
      //RecordingService().recordings[index]['title'] = newTitle;
      RecordingService().recordings.reversed.toList()[index]['title'] = newTitle;
      // 更新 ini 文件中的title  
      String devfile = RecordingService().recordings.reversed.toList()[index]['devfilePath'];
      String appfile = RecordingService().recordings.reversed.toList()[index]['appfilePath'];
      updateIniFileParameter( devfile, appfile, 'title', newTitle ); 
    });
  }
  
  void _handleMove(){
    if(selectedIndexes.isNotEmpty){

    }
  }
  
  void _handleDelete() async {
    if (selectedIndexes.isEmpty) return; // 如果没有选中卡片，直接返回
  
    // 确认删除操作
    final bool confirmDelete = await showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('确认删除', 
            style: TextStyle(  fontSize: 18, fontWeight: FontWeight.w500, ),
          ),
          content: Text('确定要删除选中的 ${selectedIndexes.length} 个录音吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false), // 取消
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true), // 确认
              child: const Text('删除', style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );
  
    if (confirmDelete != true) return; // 如果用户取消删除，直接返回
  
    // 删除选中的卡片及其对应的 .ini 文件
    final List<int> sortedIndexes = selectedIndexes.toList()..sort((a, b) => b.compareTo(a));
    for (final index in sortedIndexes) {
      //final recording = RecordingService().recordings[index];
      final recording = RecordingService().recordings.reversed.toList()[index];
      
      //final createdAt = recording['createdAt'];
      //final iniFilePath = '${infoDirectory.path}/${createdAt.replaceAll(':', '_')}.ini';
      final str1 = parseDateTimeFromPaths(devfilePath: recording['devfilePath'], appfilePath: recording['appfilePath'] );
      String iniFilePath = '${infoDirectory.path}/${str1.replaceAll(':', '_')}.ini';
  
      // 删除 .ini 文件
      try {
        final file = File(iniFilePath);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (e) {
        print('删除文件失败: $e');
      }
  
      // 从录音列表中移除
      if(RecordingService().recordings.isNotEmpty){
        RecordingService().recordings.removeAt(RecordingService().recordings.length-1-index);
      }
      //RecordingService().recordings.reversed.toList().removeAt(index);
    }
  
    // 更新 UI
    setState(() {
      selectedIndexes.clear(); // 清空选中状态
      isEditMode = false; // 退出编辑模式
      globalHomeScreenEditState = false; // 更新全局编辑状态
      // 更新全局编辑状态
      globalHomeScreenEditNotifier.value = false;
    });
  
    // 提示用户删除成功
    _showDialog('已删除 ${sortedIndexes.length} 个录音');
  }
 
  
  void _showDialog(String message) {  
    showDialog(  
      context: context,  
      barrierDismissible: true, // 点击背景关闭对话框  
      builder: (BuildContext context) {  
        return AlertDialog(  
          content: Text(message), // 设置消息内容  
        );  
      },  
    );  
    // 在 2秒 后自动关闭对话框  
    Future.delayed(const Duration(seconds: 1), () {  
      Navigator.of(context).pop(); // 关闭对话框  
    });  
  }
  
   
  Future<List<int>> _sendBluetoothCommand(List<int> command) async {  
    // 调用蓝牙管理器发送命令并接收返回值  
    final SendCommandResult response = await BluetoothManager().sendCommand(command); 
    await response.ShowCommandFeedback(context, response);

    // 检查 response 是否为 null  
    if (response.status == CommandStatus.success) {
      return response.response ?? []; // 如果 response 为 null，返回空列表 
    } else {  
      return []; 
    }  
  } 
  
  String getIniFilePath(String devfilePath, String appfilePath){
    print("getIniFilePath devfilePath[$devfilePath], appfilePath[$appfilePath].");
    final str1 = parseDateTimeFromPaths(devfilePath: devfilePath, appfilePath: appfilePath );
    print("getIniFilePath str1[$str1].");
    String iniFilePath = '${infoDirectory.path}/${str1.replaceAll(':', '_')}.ini';
    return iniFilePath;
  }
 
  
  // 根据devfilePath和appfilePath解析时间字符串
  String parseDateTimeFromPaths({String? devfilePath, String? appfilePath,}) {
    // 优先处理devfilePath
    if (devfilePath?.isNotEmpty == true) {
      return _extractTimeFromPath(devfilePath!);
    }
    // 其次处理appfilePath
    if (appfilePath?.isNotEmpty == true) {
      return _extractTimeFromPath(appfilePath!);
    }
    // 两者都为空时返回空字符串（或根据需求抛出异常）
    return 'filename';
  }
  
  // 从文件路径中提取并格式化时间
  String _extractTimeFromPath(String filePath) {
    try {
      // 1. 提取纯文件名（去除路径和扩展名）
      final fileName = _extractRawFileName(filePath);
      // 2. 检查文件名格式
      if (fileName.startsWith('audio_')) {
        // 处理 audio_YYYYMMDD_HHMMSS 格式
        return _parseAudioFileName(fileName);
      } else {
        // 处理 YYYYMMDD_HHMMSS 格式
        return _parseStandardFileName(fileName);
      }
    } on FormatException catch (e) {
      print('格式解析失败: ${e.message}');
      return '';
    } catch (e) {
      print('发生未知错误: $e');
      return '';
    }
  }
  
  
  String _parseAudioFileName(String fileName) {
    // 示例：audio_20250214_092338 -> 20250214_092338
    final dateTimeStr = fileName.replaceFirst('audio_', '');
    // 调用标准解析方法
    return _parseStandardFileName(dateTimeStr);
  }

  String _parseStandardFileName(String fileName) {
    // 1. 分割日期和时间部分
    final dateTimeParts = fileName.split('_');
    if (dateTimeParts.length != 2) {
      throw const FormatException('Invalid filename format');
    }
    // 2. 解析日期和时间
    final datePart = dateTimeParts[0];
    final timePart = dateTimeParts[1];
    // 验证长度
    if (datePart.length != 8 || timePart.length != 6) {
      throw const FormatException('Invalid datetime components length');
    }
    // 3. 构造DateTime对象
    final dt = DateTime(
      int.parse(datePart.substring(0, 4)),  // 年
      int.parse(datePart.substring(4, 6)),  // 月
      int.parse(datePart.substring(6, 8)),  // 日
      int.parse(timePart.substring(0, 2)),  // 时
      int.parse(timePart.substring(2, 4)),  // 分
      int.parse(timePart.substring(4, 6)),  // 秒
    );
    // 4. 格式化为目标字符串
    return DateFormat('yyyy-MM-dd HH:mm:ss').format(dt);
  }
  
  // 从路径中提取原始文件名（无扩展名）
  String _extractRawFileName(String path) {
    // 获取带扩展名的文件名
    final fullFileName = path.split('/').last;
    
    // 去除扩展名
    final dotIndex = fullFileName.lastIndexOf('.');
    if (dotIndex == -1) return fullFileName;
    
    return fullFileName.substring(0, dotIndex);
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
  
   
  Widget _buildUploadProgress(BuildContext context0) {
    return AnimatedBuilder(
      animation: _uploadManager,
      builder: (context, _) {
        final upload = _uploadManager;
        final isCompleted = upload.isCompleted;
        final showProgress = upload.isUploading || isCompleted;

        if (!showProgress) return const SizedBox.shrink();
        //if (!upload.isUploading) return const SizedBox.shrink();
  
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.1),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 传输进度标题
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    //"传输中 (${upload.currentIndex}/${upload.totalFiles})",
                    isCompleted 
                    ? "传输完毕" 
                    : "传输中 (${upload.currentIndex}/${upload.totalFiles})",
                    style: TextStyle(
                      fontSize: 12,
                      color: isCompleted ? const Color.fromARGB(255, 3, 5, 46) : const Color(0xFF333333),
                      fontWeight: FontWeight.w600,
                  ),),
                  if (!isCompleted) Text(
                    upload.speed,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey[600]),
                  ),
                  
                  if (upload.isUploading && !upload.isCompleted)
                    _buildWiFiTransferButton(context0),
                    
                ],
              ),
              const SizedBox(height: 4),
  
              // 动态进度条
              TweenAnimationBuilder<double>(
                tween: Tween<double>(
                  begin: upload.prevProgress,
                  //end: upload.progress,
                  end: isCompleted ? 1.0 : upload.progress,
                ),
                duration: const Duration(milliseconds: 500),
                curve: Curves.easeOut,
                builder: (context, value, _) {
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: value,
                      minHeight: 6,
                      backgroundColor: Colors.grey[200],
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        Color(0xFF6CACAC)),
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
  
              // 固定状态提示
              Text(
                isCompleted
                ? "设备文件已经全部保存到APP中"
                : "正在从设备端传输录音至APP...",
                style: TextStyle(
                  color: isCompleted ? const Color.fromARGB(255, 23, 129, 27) : Colors.blue,
                  fontSize: 12,
                  fontWeight: FontWeight.w500),
              ),
            ],
          ),
        );
      },
    );
  }
  
    
  void _showLoadingDialog(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('正在连接WiFi', style: TextStyle(fontSize:18)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text('连接中，请稍候...', style: TextStyle(color: Colors.grey[600])),
          ],
        ),
      ),
    );
  }

  Widget _buildWiFiTransferButton(BuildContext context0) {
    return ValueListenableBuilder<bool>(
      valueListenable: BluetoothManager().wifiChannelNotifier,
      builder: (context, isWiFi, _) {
        
        return TextButton(
            style: TextButton.styleFrom(
            //padding: EdgeInsets.zero, // 移除内边距
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4), // 增加内边距
            //minimumSize: Size.zero, // 取消最小尺寸限制
            minimumSize: const Size(40, 24), // 显式设置最小尺寸（原假设为0，现增大）
            tapTargetSize: MaterialTapTargetSize.shrinkWrap, // 缩小点击区域
          ),
          
          onPressed: _isConnecting 
            ? null // 禁用按钮
            :() async {
            if (isWiFi) return;
            setState(() => _isConnecting = true); // 标记为连接中
            
            final wifiManager = WiFiManager();
            final bool isWifiEnabled = await wifiManager.checkWifiEnabled();
            if (!isWifiEnabled) {
              showDialog(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('WiFi未开启'),
                  content: const Text('请先打开手机的WiFi连接功能'),
                  actions: [
                    TextButton(
                      onPressed: () {
                        _isConnecting = false;
                        Navigator.pop(context);
                      },
                      child: const Text('确定'),
                    ),
                  ],
                ),
              );
              return;
            }
            
            // 显示加载对话框
            _showLoadingDialog(context0);
            
            if(globalWifiMode == false){
              List<int> wifiCmd = [0xf3, 0x01];  // 打开设备wifi功能
              List<int> wifiResponse = await _sendBluetoothCommand(wifiCmd);
              print("发送打开wifi指令到设备: $wifiCmd.");
              await Future.delayed(const Duration(milliseconds: 2000));
              if (wifiResponse.isNotEmpty && wifiResponse[0] == 0xf3 && wifiResponse[1] == 0x01) { //&& wifiResponse[2] == 0x01) {
                globalWifiMode = true;
                print("设备打开wifi成功.");        
              }else{
                print("设备打开wifi失败.");
                Navigator.of(context0).pop(); // 关闭加载对话框
                _showErrorDialog(context0, 'WiFi切换失败', '设备打开wifi失败，请重试');
                _isConnecting = false;
                return;
              }
              
            } 
            
            try {
              final success = await _wifiManager.connect().timeout(
                const Duration(seconds: 30), // 增加超时控制
                onTimeout: () {
                  print("WiFi或socket连接超时");
                  return false;
                },
              );

              Navigator.of(context0).pop(); // 关闭加载对话框

              if (success) {
                print("All tcp socket连接成功");
                await Future.delayed(const Duration(milliseconds: 600));
                bool relv = await BluetoothManager().switchToWiFiChannel();
                if(relv){
                  _uploadManager.updateState(
                    isUploading: true,
                    useWiFiChannel: true
                  );
                }else{
                  _showErrorDialog(context0, '通道失败', 'WiFi通道切换失败，请重试');
                }
              } else {
                _showErrorDialog(context0, '连接失败', 'WiFi或socket连接失败，请重试');
              }
            } catch (e) {
              Navigator.of(context0).pop(); // 确保异常时关闭对话框
              _showErrorDialog(context0, '发生错误', '连接过程发生异常: ${e.toString()}');
            } finally {
              if (mounted) {
                setState(() => _isConnecting = false); // 重置连接状态
              }
            }
            
          },
          child: Text(
            'WiFi快传',
            style: TextStyle(
              color: _isConnecting 
                ? Colors.grey 
                : (isWiFi ? Colors.grey : const Color.fromARGB(255, 6, 98, 173)),
              fontSize: 12, fontWeight: FontWeight.bold
            ),
          ),
        );
      },
    );
  }
  
  // 统一错误提示方法
  void _showErrorDialog(BuildContext context, String title, String message) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize:18)),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

      
}


// 动态录音动画（波浪）  
class RecordingWaveAnimation extends StatefulWidget {  
  const RecordingWaveAnimation({super.key});  

  @override  
  _RecordingWaveAnimationState createState() => _RecordingWaveAnimationState();  
}  

class _RecordingWaveAnimationState extends State<RecordingWaveAnimation>  
    with SingleTickerProviderStateMixin {  
  late AnimationController _controller;  

  @override  
  void initState() {  
    super.initState();  
    _controller = AnimationController(  
      duration: const Duration(milliseconds: 1000), // 控制动画周期  
      vsync: this,  
    )..repeat(); // 循环播放动画  
  }  

  @override  
  void dispose() {  
    _controller.dispose(); // 释放动画资源  
    super.dispose();  
  }  

  @override  
  Widget build(BuildContext context) {  
    return SizedBox(  
      width: 40,  
      height: 12,  
      child: AnimatedBuilder(  
        animation: _controller,  
        builder: (context, child) {  
          return Row(  
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,  
            children: List.generate(10, (index) {  
              final animationValue = (_controller.value + index * 0.2) % 1.0;  
              final heightValue = 3 + 12 * (0.5 + 0.5 * sin(2 * pi * animationValue));  
              return Container(  
                width: 1.0,  
                height: heightValue,  
                decoration: BoxDecoration(  
                  color: Colors.red, // 波浪条的颜色  
                  borderRadius: BorderRadius.circular(2),  
                ),  
              );  
            }),  
          );  
        },  
      ),  
    );  
  }  
}  


// 全局上传状态管理类 
class UploadManager  extends ChangeNotifier {
  static final UploadManager _instance = UploadManager._internal();
  factory UploadManager() => _instance;
  UploadManager._internal();
  
  bool _isCompleted = false;
  bool get isCompleted => _isCompleted;

  bool _isUploading = false;
  int _currentIndex = 0;
  int _totalFiles = 0;
  //double _progress = 0;
  String _speed = "0 KB/S";
  
  bool _useWiFiChannel = false;
  final WiFiManager _wifiManager = WiFiManager();
  
  bool get isUploading => _isUploading;
  int get currentIndex => _currentIndex;
  int get totalFiles => _totalFiles;
  double get progress => _progress;
  String get speed => _speed;
  double get prevProgress => _prevProgress;
  
  double _prevProgress = 0;
  double _progress = 0;
  
  void complete() {
    _isCompleted = true;
    if (_useWiFiChannel) {
      _wifiManager.disconnect();
    }
    notifyListeners();
  }

  void updateState({
    bool? isUploading,
    int? currentIndex,
    int? totalFiles,
    double? progress,
    String? speed,
    bool? useWiFiChannel,
  }) {
    
    _isUploading = isUploading ?? _isUploading;
    _currentIndex = currentIndex ?? _currentIndex;
    _totalFiles = totalFiles ?? _totalFiles;
    //_progress = progress ?? _progress;
    if (progress != null) {
      _prevProgress = _progress;
      _progress = progress.clamp(0.0, 1.0);
    }
    _speed = speed ?? _speed;
    _useWiFiChannel = useWiFiChannel ?? _useWiFiChannel;
    //_notify();
    notifyListeners();
  }
  
  void resetTransfer() {
    _prevProgress = 0;
    _progress = 0;
    notifyListeners();
  }

  void reset() {
    _prevProgress = 0;
    _progress = 0;
    _isCompleted = false;
    updateState(
      isUploading: false,
      currentIndex: 0,
      totalFiles: 0,
      progress: 0,
      speed: "0 KB/s",
      
    );
  }
}