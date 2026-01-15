import 'package:path_provider/path_provider.dart'; 
import 'package:intl/intl.dart';  
import 'dart:io';  
import 'ini_file_setting.dart';
import 'globals.dart';
import 'BluetoothManager.dart';
import 'dart:convert';
import 'package:path/path.dart' as p; // 导入 path 库  


class RecordingService {  
  static final RecordingService _instance = RecordingService._internal();  
  factory RecordingService() => _instance;  

  RecordingService._internal();  
  
  File? _audioFileTemp;
  IOSink? _audioSinkTemp;

  //DateTime? globalRecordingStartTime; // 全局录音开始时间  
  List<Map<String, dynamic>> recordings = []; // 全局录音列表  
  late String iniFilePath;
  final DateFormat dateFormat = DateFormat('yyyy-MM-dd HH:mm:ss');  
  
  Future<void> createRecordCard(String timestamp, String duration, String filePath) async { 
    Map<String, dynamic> newRecording = {  
      'title': timestamp,  
      'createdAt': timestamp,  
      'duration': duration,  
      'source': 'NOTE',  
      'fileLocation1': 'DEV',  
      'fileLocation2': '',  
      'isTranscribed': false,  
      'isSummarized': false,  
      'isMindMapped': false,  
      'isUnread': true,  
      'devfilePath': filePath,  
      'appfilePath': '',  
      'id': '',  
    }; 
        
    final directory = await getExternalStorageDirectory();
    Directory infoDirectory = Directory('${directory!.parent.path}/info');  
    if (!await infoDirectory.exists()) {  
      await infoDirectory.create(recursive: true);  
    }  
    String iniFileName = '${timestamp.replaceAll(':', '_')}.ini'; // 替换":" 避免文件名问题  
    iniFilePath = '${infoDirectory.path}/$iniFileName'; 
     
    File iniFile = File(iniFilePath); 
    // 检查 ini 文件是否已经存在 
    if (await iniFile.exists()) {  
      print("INI 文件已存在，退出函数.");  
      return; // 文件已存在，直接退出  
    }  
    recordings.add(newRecording);  
    print("设备录音信息已添加到全局列表: $newRecording"); 
    // 保存录音信息到 ini 文件  
    await iniFile.writeAsString(  
        '[Recording]\ntitle=$timestamp\ncreatedAt=$timestamp\nduration=${newRecording['duration']}\nsource=NOTE\nfileLocation1=${newRecording['fileLocation1']}\nfileLocation2=${newRecording['fileLocation2']}\nisTranscribed=${newRecording['isTranscribed']}\nisSummarized=${newRecording['isSummarized']}\nisMindMapped=${newRecording['isMindMapped']}\nisUnread=${newRecording['isUnread']}\ndevfilePath=${newRecording['devfilePath']}\nappfilePath=${newRecording['appfilePath']}\nid=${newRecording['id']}\n'); 
  } 
  
  // 更新ini文件的部分记录
  Future<void> updateIniFile({required String filePath, required Map<String, String> updates,}) async {
    // 读取现有文件内容
    final file = File(filePath);
    final lines = await file.exists() ? await file.readAsLines() : [];
  
    // 解析现有内容到Map
    final Map<String, String> currentData = {};
    bool isRecordingSection = false;
  
    for (final line in lines) {
      if (line.trim() == '[Recording]') {
        isRecordingSection = true;
        continue;
      }
  
      if (isRecordingSection && line.contains('=')) {
        final parts = line.split('=');
        if (parts.length == 2) {
          currentData[parts[0].trim()] = parts[1].trim();
        }
      }
    }
    // 应用更新
    currentData.addAll(updates);
    // 构建新内容
    final content = StringBuffer()
      ..writeln('[Recording]')
      ..writeln('title=${currentData['title'] ?? ''}')
      ..writeln('createdAt=${currentData['createdAt'] ?? ''}')
      ..writeln('duration=${currentData['duration'] ?? ''}')
      ..writeln('source=${currentData['source'] ?? ''}')
      ..writeln('fileLocation1=${currentData['fileLocation1'] ?? ''}')
      ..writeln('fileLocation2=${currentData['fileLocation2'] ?? ''}')
      ..writeln('isTranscribed=${currentData['isTranscribed'] ?? ''}')
      ..writeln('isSummarized=${currentData['isSummarized'] ?? ''}')
      ..writeln('isMindMapped=${currentData['isMindMapped'] ?? ''}')
      ..writeln('isUnread=${currentData['isUnread'] ?? ''}')
      ..writeln('devfilePath=${currentData['devfilePath'] ?? ''}')
      ..writeln('appfilePath=${currentData['appfilePath'] ?? ''}')
      ..writeln('id=${currentData['id'] ?? ''}');
    // 写回文件
    await file.writeAsString(content.toString());
  }
  
  // 更新指定标题的录音记录
  void updateRecordingByTitle({required String devfilePath, required Map<String, dynamic> updates,}) {
    // 查找匹配的索引
    final index = recordings.indexWhere(
      (recording) => recording['devfilePath'] == devfilePath,
    );
  
    if (index != -1) {
      // 合并原有数据与新参数
      final updatedRecording = {
        ...recordings[index], // 保留原有字段
        ...updates,          // 应用更新字段
      };
      // 替换原记录
      recordings[index] = updatedRecording;
    } else {
      // 未找到记录的处理方案（可选）
      print('未找到devfilePath为"$devfilePath"的录音记录');
      // 或者抛出异常：throw Exception('找不到录音记录: $title');
    }
  }
  
  
  Future<void> updateRecordCard(String timestamp, String fileName) async { 
    final directory = await getExternalStorageDirectory();
    final pcmDirectory = Directory('${directory!.parent.path}/pcm'); 
    if (!await pcmDirectory.exists()) {  
      await pcmDirectory.create(recursive: true);  
    } 
    final appFilePath = p.join(pcmDirectory.path, fileName); 
    Directory infoDirectory = Directory('${directory.parent.path}/info');  
    if (!await infoDirectory.exists()) {  
      await infoDirectory.create(recursive: true);  
    }  
    String iniFileName = '${timestamp.replaceAll(':', '_')}.ini'; // 替换":" 避免文件名问题  
    iniFilePath = '${infoDirectory.path}/$iniFileName'; 
    final partialUpdates = {  
      'fileLocation1': '',  
      'fileLocation2': 'APP', 
      'devfilePath': '',  
      'appfilePath': appFilePath,  
    }; 
    await updateIniFile( filePath: iniFilePath, updates: partialUpdates,);  
    // 更新录音的状态
    updateRecordingByTitle( devfilePath: fileName, updates: partialUpdates,);

  } 

  // 开始录音  
  void startRecording(DateTime dtime, bool isBluetoothConnected, String filePath) async {  
    globalRecordingStartTime = dtime;//DateTime.now();  
    print("全局录音开始时间: $globalRecordingStartTime");  

    String timestamp = dateFormat.format(dtime);//DateTime.now());  
    Map<String, dynamic> newRecording = {  
      'title': timestamp,  
      'createdAt': timestamp,  
      'duration': '00:00:00',  
      'source': 'NOTE',  
      'fileLocation1': isBluetoothConnected ? 'DEV' : '',  
      'fileLocation2': isBluetoothConnected ? '' : 'APP',  
      'isTranscribed': false,  
      'isSummarized': false,
      'isMindMapped': false,  
      'isUnread': true,  
      'devfilePath': '',  
      'appfilePath': isBluetoothConnected ? '' : filePath,  
      'id': '',  
    };  
    recordings.add(newRecording);  
    print("录音信息已添加到全局列表: $newRecording");  
    globalRecordingTitle = timestamp;
    
    final directory = await getExternalStorageDirectory();
    Directory infoDirectory = Directory('${directory!.parent.path}/info');  
    if (!await infoDirectory.exists()) {  
      await infoDirectory.create(recursive: true);  
    }  
    String iniFileName = '${timestamp.replaceAll(':', '_')}.ini'; // 替换":" 避免文件名问题  
    iniFilePath = '${infoDirectory.path}/$iniFileName';  
    
    // 保存录音信息到 ini 文件  
    File iniFile = File(iniFilePath);  
    await iniFile.writeAsString(  
        '[Recording]\ntitle=$timestamp\ncreatedAt=$timestamp\nduration=00:00:00\nsource=NOTE\nfileLocation1=${newRecording['fileLocation1']}\nfileLocation2=${newRecording['fileLocation2']}\nisTranscribed=${newRecording['isTranscribed']}\nisSummarized=${newRecording['isSummarized']}\nisMindMapped=${newRecording['isMindMapped']}\nisUnread=${newRecording['isUnread']}\ndevfilePath=${newRecording['devfilePath']}\nappfilePath=${newRecording['appfilePath']}\nid=${newRecording['id']}\n'); 
  }  
  
  Future<String> _createAudioFile() async {  
    
    final directory = await getExternalStorageDirectory();
    final aimicDirectory = Directory('${directory!.parent.path}/pcm'); 
    if (!aimicDirectory.existsSync()) {  
      aimicDirectory.createSync(recursive: true);  
    }  
    DateTime now = DateTime.now();
    // 格式化文件名称为 audio_YYYYMMDD_HHMMSS.wav , 
    // storage/emulated/0/Android/data/com.example.aimic/pcm/audio_20241107_103048.wav
    _audioFileTemp = File('${aimicDirectory.path}/audio_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'  
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}.wav');  
    
    _audioSinkTemp = _audioFileTemp!.openWrite(); // 打开文件流      
    await Future.delayed(const Duration(milliseconds: 50));
    return _audioFileTemp!.path;
    //_audioSinkTemp?.close();  
    //_audioSinkTemp = null;  
    //_audioFileTemp = null;  
  }

  // 停止录音  
  Future<void> stopRecording(bool isBluetoothConnected, String? appFilePath, String? devFilePath, bool isTranscribed) async {  
    if (globalRecordingStartTime == null) {  
      print("录音尚未开始，无法停止");  
      return;  
    }  
    Duration duration = DateTime.now().difference(globalRecordingStartTime!);  
    String durationString = _formatDuration(duration);  
    print("录音持续时间: $durationString");  

    if (recordings.isNotEmpty) {  
      Map<String, dynamic> lastRecording = recordings.last;  
      lastRecording['duration'] = durationString;
      final iniSetting = IniFileSetting(iniFilePath);   // 创建 IniFileSetting 实例 
      await iniSetting.updateIniFile(iniFilePath, "duration", durationString);
      
      if(devFilePath == 'disconnected'){
        lastRecording['devfilePath'] = ''; 
        lastRecording['fileLocation1'] = '';
        await iniSetting.updateIniFile(iniFilePath, "devfilePath", '');
        await iniSetting.updateIniFile(iniFilePath, "fileLocation1", '');
        print("录音appFilePath: $appFilePath");
        if(appFilePath != null && appFilePath.isNotEmpty){
          lastRecording['appfilePath'] = appFilePath; 
          lastRecording['fileLocation2'] = 'APP';  
          await iniSetting.updateIniFile(iniFilePath, "appfilePath", appFilePath);
          await iniSetting.updateIniFile(iniFilePath, "fileLocation2", 'APP');
        }else{
          lastRecording['appfilePath'] = ''; 
          lastRecording['fileLocation2'] = '';  
          await iniSetting.updateIniFile(iniFilePath, "appfilePath", '');
          await iniSetting.updateIniFile(iniFilePath, "fileLocation2", '');
        }
        if(isTranscribed){
          lastRecording['isTranscribed'] = true;
          await iniSetting.updateIniFile(iniFilePath, "isTranscribed", 'true');
        }
        globalRecordingStartTime = null; // 清理全局录音开始时间 
        globalRecordingTitle = ""; 
        return;
      }
      
      if ( (appFilePath != null && appFilePath.isNotEmpty) || devFilePath == 'nofile') {
        String tempFilePath;
        if(devFilePath == 'nofile'){
          tempFilePath = await _createAudioFile();
          print("tempFilePath: $tempFilePath");
          _audioSinkTemp?.close();  
          _audioSinkTemp = null;  
          _audioFileTemp = null;
        }else{
          tempFilePath = appFilePath!; 
        }
        lastRecording['appfilePath'] = tempFilePath;//appFilePath; 
        lastRecording['fileLocation2'] = 'APP';  
        await iniSetting.updateIniFile(iniFilePath, "appfilePath", appFilePath!);
        await iniSetting.updateIniFile(iniFilePath, "fileLocation2", 'APP');
      }
      
      if(globalRecordMode == "边录音边上传" || globalRealRecMode || devFilePath == 'nofile')
      {
        if (devFilePath != null && devFilePath.isNotEmpty){
          List<int> fileNameBytes = utf8.encode(devFilePath);  
          int length = fileNameBytes.length;
          if(globalTestFlag == false){
            List<int> command = [0x05, length, ...fileNameBytes];
            await BluetoothManager().sendCommand(command);
            print("delete File from App Bluetooth command[$command] sent.");
          }
          lastRecording['devfilePath'] = ''; 
          lastRecording['fileLocation1'] = '';
          await iniSetting.updateIniFile(iniFilePath, "devfilePath", '');
          await iniSetting.updateIniFile(iniFilePath, "fileLocation1", ''); 
        }
      }else if (devFilePath != null && devFilePath.isNotEmpty ) {
        lastRecording['devfilePath'] = devFilePath; 
        lastRecording['fileLocation1'] = 'DEV';
        await iniSetting.updateIniFile(iniFilePath, "devfilePath", devFilePath);
        await iniSetting.updateIniFile(iniFilePath, "fileLocation1", 'DEV');
        
        final formattedTime = formatFileName(devFilePath);
        // 比较时间戳是否需要更新
        if (formattedTime != lastRecording['createdAt']) {
          // 生成新文件名
          final newFileName = '${formattedTime.replaceAll(':', '_')}.ini';
          final newPath = '${iniFilePath.substring(0, iniFilePath.lastIndexOf('/'))}/$newFileName';
          
          try {
            // 重命名文件
            await File(iniFilePath).rename(newPath);
            print("INI文件已重命名为: $newPath");
            // 更新全局路径
            iniFilePath = newPath;
            
          } catch (e) {
            print("重命名文件失败: $e");
          }
        }
        
      }
      if(isTranscribed){
        lastRecording['isTranscribed'] = true;
        await iniSetting.updateIniFile(iniFilePath, "isTranscribed", 'true');
      }
      print("更新后的录音信息lastRecording : $lastRecording");
    }  
    globalRecordingStartTime = null; // 清理全局录音开始时间 
    globalRecordingTitle = ""; 
  }  

  // 格式化持续时间  
  String _formatDuration(Duration duration) {  
    String twoDigits(int n) => n.toString().padLeft(2, '0');  
    String twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));  
    String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));  
    return "${twoDigits(duration.inHours)}:$twoDigitMinutes:$twoDigitSeconds";  
  }  
  
  /*String formatFileName(String fileName) {  // "20250123_184445.opus" 转换为 “2025-01-23 18:44:45”
    // 去掉文件扩展名  
    String baseName = fileName.split('.')[0]; 
    // 提取日期和时间部分  
    String datePart = baseName.substring(0, 8); // 前8个字符  
    String timePart = baseName.substring(9);    // 从第10个字符开始  
    // 格式化日期为 YYYY-MM-DD  
    String formattedDate = '${datePart.substring(0, 4)}-${datePart.substring(4, 6)}-${datePart.substring(6, 8)}';  
    // 格式化时间为 HH:MM:SS  
    String formattedTime = '${timePart.substring(0, 2)}:${timePart.substring(2, 4)}:${timePart.substring(4, 6)}';  
    // 返回最终格式化的字符串  
    return '$formattedDate $formattedTime';  
  }*/ 
  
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
  
  
}