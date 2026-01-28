import React, { useState } from 'react';
import { Inspect } from '../atoms/ComponentInspector';
import { ArrowLeft, RefreshCw, Search, XCircle, Battery, HardDrive, Hash, WifiOff, Clock3, Info, Bluetooth, Loader2, AlertTriangle } from 'lucide-react';

const DEVICE_INFO = {
  name: 'AI Note-6734',
  connected: true,
  battery: '76%',
  storage: '10976 KB已用 / 59377 MB',
  model: 'AI Note',
  deviceId: 'D6261BB8-7D95-4FBD-B40F-11D52EC09CEC',
  firmware: 'v69.29.26',
  timeSync: 'Not Synced',
  wifiMode: 'Disabled'
};

const CardDeviceView = ({ onBack }) => {
  const [isScanning, setIsScanning] = useState(false);
  const [isConnecting, setIsConnecting] = useState(false);
  const [bluetoothEnabled] = useState(true);
  const [connectedDevice, setConnectedDevice] = useState(DEVICE_INFO);
  const [discoveredDevices, setDiscoveredDevices] = useState([]);

  const handleScan = () => {
    setIsScanning(true);
    setDiscoveredDevices([]);
    setTimeout(() => {
      setDiscoveredDevices([
        { id: 1, name: 'AI Note-1234', rssi: -45 },
        { id: 2, name: 'Echo Recorder', rssi: -62 },
      ]);
      setIsScanning(false);
    }, 2500);
  };

  const handleConnect = (device) => {
    setIsConnecting(true);
    setTimeout(() => {
      setConnectedDevice({ ...DEVICE_INFO, name: device.name });
      setDiscoveredDevices([]);
      setIsConnecting(false);
    }, 1500);
  };

  const handleDisconnect = () => {
    setConnectedDevice(null);
  };

  return (
    <div className="relative h-full w-full bg-black text-white overflow-hidden">
      {/* Background decorations */}
      <div className="absolute inset-0 pointer-events-none">
        <div className="absolute top-[-30px] right-[-30px] w-64 h-64 bg-blue-600/12 rounded-full blur-[80px]" />
        <div className="absolute bottom-1/4 left-[-80px] w-72 h-72 bg-purple-600/8 rounded-full blur-[100px]" />
      </div>

      {/* Connecting Overlay */}
      {isConnecting && (
        <div className="absolute inset-0 z-50 bg-black/70 backdrop-blur-sm flex flex-col items-center justify-center">
          <div className="w-16 h-16 rounded-full bg-blue-600/20 border border-blue-500/30 flex items-center justify-center mb-4">
            <Loader2 className="w-8 h-8 text-blue-400 animate-spin" />
          </div>
          <div className="text-white font-medium">正在连接...</div>
          <div className="text-gray-500 text-sm mt-1">请稍候</div>
        </div>
      )}

      <div className="relative z-10 h-full flex flex-col p-4">
        {/* Header */}
        <div className="relative mb-4 h-14 px-1 flex items-center">
          <button
            onClick={onBack}
            className="w-12 h-12 rounded-full bg-white/5 border border-white/10 flex items-center justify-center text-gray-200 hover:bg-white/10 active:scale-95 transition-all pointer-events-auto relative z-10"
            aria-label="返回"
          >
            <ArrowLeft className="w-5 h-5" />
          </button>
          <div className="absolute inset-x-0 text-center pointer-events-none">
            <div className="text-sm font-semibold text-gray-100">录音设备</div>
          </div>
          <div className="w-12 h-12" />
        </div>

        {/* Bluetooth Status Warning */}
        {!bluetoothEnabled && (
          <div className="mb-4 p-4 rounded-2xl bg-yellow-900/30 border border-yellow-500/30 flex items-center gap-3">
            <AlertTriangle className="w-5 h-5 text-yellow-400 shrink-0" />
            <div>
              <div className="text-yellow-400 font-medium text-sm">蓝牙未启用</div>
              <div className="text-yellow-400/70 text-xs mt-0.5">请在系统设置中开启蓝牙以连接设备</div>
            </div>
          </div>
        )}

        <div className="flex-1 overflow-y-auto">
          {connectedDevice ? (
            /* Connected Device Card */
            <div className="bg-gradient-to-br from-gray-900 to-gray-900/80 border border-white/10 rounded-3xl p-4 shadow-[0_20px_60px_rgba(0,0,0,0.4)]">
              <div className="flex items-center justify-between mb-4">
                <div className="text-lg font-bold">{connectedDevice.name}</div>
                <div className="flex items-center text-sm text-green-400 gap-2">
                  <div className="w-2.5 h-2.5 rounded-full bg-green-400 animate-pulse" />
                  已连接
                </div>
              </div>
              <div className="divide-y divide-gray-800/80">
                <div className="py-3">
                  <div className="text-xs font-semibold text-gray-500 mb-2 flex items-center gap-2 uppercase tracking-wider"><Info className="w-4 h-4" /> 设备状态</div>
                  <div className="space-y-2 text-sm text-gray-200">
                    <div className="flex items-center justify-between gap-3">
                      <div className="flex items-center gap-2 text-gray-300"><Battery className="w-4 h-4" /> 电量</div>
                      <span>{connectedDevice.battery}</span>
                    </div>
                    <div className="flex items-center justify-between gap-3">
                      <div className="flex items-center gap-2 text-gray-300"><HardDrive className="w-4 h-4" /> 存储</div>
                      <span>{connectedDevice.storage}</span>
                    </div>
                  </div>
                </div>
                <div className="py-3">
                  <div className="text-xs font-semibold text-gray-500 mb-2 uppercase tracking-wider">产品信息</div>
                  <div className="space-y-2 text-sm text-gray-200">
                    <div className="flex items-center justify-between gap-3">
                      <div className="flex items-center gap-2 text-gray-300"><Info className="w-4 h-4" /> 型号</div>
                      <span>{connectedDevice.model}</span>
                    </div>
                    <div className="flex items-center justify-between gap-3">
                      <div className="flex items-center gap-2 text-gray-300"><Hash className="w-4 h-4" /> 设备ID</div>
                      <span className="text-xs text-gray-400 text-right">{connectedDevice.deviceId}</span>
                    </div>
                  </div>
                </div>
                <div className="py-3">
                  <div className="text-xs font-semibold text-gray-500 mb-2 uppercase tracking-wider">版本信息</div>
                  <div className="flex items-center justify-between gap-3 text-sm text-gray-200">
                    <div className="flex items-center gap-2 text-gray-300"><Info className="w-4 h-4" /> 固件</div>
                    <span>{connectedDevice.firmware}</span>
                  </div>
                </div>
                <div className="py-3">
                  <div className="text-xs font-semibold text-gray-500 mb-2 uppercase tracking-wider">时间同步</div>
                  <div className="flex items-center justify-between gap-3 text-sm text-gray-200">
                    <div className="flex items-center gap-2 text-gray-300"><Clock3 className="w-4 h-4" /> 状态</div>
                    <span>{connectedDevice.timeSync}</span>
                  </div>
                </div>
                <div className="py-3">
                  <div className="text-xs font-semibold text-gray-500 mb-2 uppercase tracking-wider">WiFi 状态</div>
                  <div className="flex items-center justify-between gap-3 text-sm text-gray-200">
                    <div className="flex items-center gap-2 text-gray-300"><WifiOff className="w-4 h-4" /> WiFi 模式</div>
                    <span>{connectedDevice.wifiMode}</span>
                  </div>
                </div>
              </div>
            </div>
          ) : isScanning ? (
            /* Scanning View */
            <div className="flex flex-col items-center justify-center py-16">
              <div className="relative w-24 h-24 mb-6">
                <div className="absolute inset-0 rounded-full border-2 border-blue-500/30 animate-ping" />
                <div className="absolute inset-2 rounded-full border-2 border-blue-500/50 animate-ping" style={{ animationDelay: '0.3s' }} />
                <div className="absolute inset-4 rounded-full border-2 border-blue-500/70 animate-ping" style={{ animationDelay: '0.6s' }} />
                <div className="absolute inset-0 flex items-center justify-center">
                  <Bluetooth className="w-10 h-10 text-blue-400" />
                </div>
              </div>
              <div className="text-white font-medium">正在搜索设备...</div>
              <div className="text-gray-500 text-sm mt-1">请确保设备处于配对模式</div>
            </div>
          ) : discoveredDevices.length > 0 ? (
            /* Discovered Devices List */
            <div className="space-y-3">
              <div className="text-xs text-gray-500 font-medium px-1">发现的设备</div>
              {discoveredDevices.map((device) => (
                <button
                  key={device.id}
                  onClick={() => handleConnect(device)}
                  className="w-full bg-gray-900/80 border border-gray-800 rounded-2xl p-4 flex items-center gap-4 hover:bg-gray-800/80 transition-colors"
                >
                  <div className="w-12 h-12 rounded-xl bg-blue-600/20 border border-blue-500/30 flex items-center justify-center">
                    <Bluetooth className="w-6 h-6 text-blue-400" />
                  </div>
                  <div className="flex-1 text-left">
                    <div className="text-white font-medium">{device.name}</div>
                    <div className="text-gray-500 text-xs">信号强度: {device.rssi} dBm</div>
                  </div>
                </button>
              ))}
            </div>
          ) : (
            /* Empty State */
            <div className="flex flex-col items-center justify-center py-16">
              <div className="w-20 h-20 rounded-full bg-gray-800/50 border border-gray-700 flex items-center justify-center mb-4">
                <Bluetooth className="w-10 h-10 text-gray-600" />
              </div>
              <div className="text-gray-400 font-medium">未连接设备</div>
              <div className="text-gray-600 text-sm mt-1">点击下方按钮搜索附近设备</div>
            </div>
          )}

          {/* Action Buttons */}
          <div className="mt-5 space-y-3">
            <div className="flex gap-3">
              <button 
                onClick={() => {}}
                className="flex-1 py-3 rounded-2xl bg-gray-800 border border-gray-700 text-gray-200 hover:bg-gray-750 transition-colors flex items-center justify-center gap-2 text-sm font-medium"
              >
                <RefreshCw className="w-4 h-4" /> 刷新
              </button>
              <button 
                onClick={handleScan}
                disabled={isScanning}
                className="flex-1 py-3 rounded-2xl bg-blue-900 border border-blue-700 text-white hover:bg-blue-800 transition-colors flex items-center justify-center gap-2 text-sm font-medium disabled:opacity-50"
              >
                {isScanning ? <Loader2 className="w-4 h-4 animate-spin" /> : <Search className="w-4 h-4" />}
                {isScanning ? '搜索中...' : '搜索设备'}
              </button>
            </div>
            {connectedDevice && (
              <button 
                onClick={handleDisconnect}
                className="w-full py-3 rounded-2xl bg-red-900/80 border border-red-800 text-red-100 hover:bg-red-800 transition-colors flex items-center justify-center gap-2 text-sm font-semibold shadow-[0_12px_30px_rgba(239,68,68,0.25)]"
              >
                <XCircle className="w-4 h-4" /> 断开连接
              </button>
            )}
          </div>
        </div>
      </div>
    </div>
  );
};

export default CardDeviceView;
