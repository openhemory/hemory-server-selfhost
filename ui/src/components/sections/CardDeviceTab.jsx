import React from 'react';
import { ArrowLeft, RefreshCw, Search, XCircle, Battery, HardDrive, Hash, WifiOff, Clock3, Info } from 'lucide-react';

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
  return (
    <div className="relative h-full w-full bg-black text-white overflow-hidden">
      <div className="absolute inset-0 pointer-events-none opacity-15" style={{ backgroundImage: "radial-gradient(circle at 30% 20%, rgba(96,165,250,0.12), transparent 25%), radial-gradient(circle at 80% 10%, rgba(167,139,250,0.08), transparent 28%)" }} />
      <div className="relative z-10 h-full flex flex-col p-4">
        <div className="relative mb-4 h-14 px-1 flex items-center">
          <button
            onClick={onBack}
            className="w-12 h-12 rounded-full bg-white/5 border border-white/10 flex items-center justify-center text-gray-200 hover:bg-white/10 active:scale-95 transition-all pointer-events-auto relative z-10"
            aria-label="返回"
          >
            <ArrowLeft className="w-5 h-5" />
          </button>
          <div className="absolute inset-x-0 text-center pointer-events-none">
            <div className="text-sm font-semibold text-gray-100">Connected Device</div>
          </div>
          <div className="w-12 h-12" />
        </div>

        <div className="flex-1 overflow-y-auto">
          <div className="bg-gradient-to-br from-gray-900 to-gray-900/80 border border-white/10 rounded-3xl p-4 shadow-[0_20px_60px_rgba(0,0,0,0.4)]">
            <div className="flex items-center justify-between mb-4">
              <div className="text-lg font-bold">{DEVICE_INFO.name}</div>
              <div className="flex items-center text-sm text-green-400 gap-2">
                <div className="w-2.5 h-2.5 rounded-full bg-green-400" />
                Connected
              </div>
            </div>
            <div className="divide-y divide-gray-800/80">
              <div className="py-3">
                <div className="text-xs font-semibold text-gray-500 mb-2 flex items-center gap-2 uppercase tracking-wider"><Info className="w-4 h-4" /> Device Status</div>
                <div className="space-y-2 text-sm text-gray-200">
                  <div className="flex items-center justify-between gap-3">
                    <div className="flex items-center gap-2 text-gray-300"><Battery className="w-4 h-4" /> Battery</div>
                    <span>{DEVICE_INFO.battery}</span>
                  </div>
                  <div className="flex items-center justify-between gap-3">
                    <div className="flex items-center gap-2 text-gray-300"><HardDrive className="w-4 h-4" /> Storage</div>
                    <span>{DEVICE_INFO.storage}</span>
                  </div>
                </div>
              </div>
              <div className="py-3">
                <div className="text-xs font-semibold text-gray-500 mb-2 uppercase tracking-wider">Product Info</div>
                <div className="space-y-2 text-sm text-gray-200">
                  <div className="flex items-center justify-between gap-3">
                    <div className="flex items-center gap-2 text-gray-300"><Info className="w-4 h-4" /> Model</div>
                    <span>{DEVICE_INFO.model}</span>
                  </div>
                  <div className="flex items-center justify-between gap-3">
                    <div className="flex items-center gap-2 text-gray-300"><Hash className="w-4 h-4" /> Device ID</div>
                    <span className="text-xs text-gray-400 text-right">{DEVICE_INFO.deviceId}</span>
                  </div>
                </div>
              </div>
              <div className="py-3">
                <div className="text-xs font-semibold text-gray-500 mb-2 uppercase tracking-wider">Version Info</div>
                <div className="flex items-center justify-between gap-3 text-sm text-gray-200">
                  <div className="flex items-center gap-2 text-gray-300"><Info className="w-4 h-4" /> Firmware</div>
                  <span>{DEVICE_INFO.firmware}</span>
                </div>
              </div>
              <div className="py-3">
                <div className="text-xs font-semibold text-gray-500 mb-2 uppercase tracking-wider">Time Sync</div>
                <div className="flex items-center justify-between gap-3 text-sm text-gray-200">
                  <div className="flex items-center gap-2 text-gray-300"><Clock3 className="w-4 h-4" /> Status</div>
                  <span>{DEVICE_INFO.timeSync}</span>
                </div>
              </div>
              <div className="py-3">
                <div className="text-xs font-semibold text-gray-500 mb-2 uppercase tracking-wider">Wifi Status</div>
                <div className="flex items-center justify-between gap-3 text-sm text-gray-200">
                  <div className="flex items-center gap-2 text-gray-300"><WifiOff className="w-4 h-4" /> WiFi Mode</div>
                  <span>{DEVICE_INFO.wifiMode}</span>
                </div>
              </div>
            </div>
          </div>

          <div className="mt-5 space-y-3">
            <div className="flex gap-3">
              <button className="flex-1 py-3 rounded-2xl bg-gray-800 border border-gray-700 text-gray-200 hover:bg-gray-750 transition-colors flex items-center justify-center gap-2 text-sm font-medium">
                <RefreshCw className="w-4 h-4" /> Refresh
              </button>
              <button className="flex-1 py-3 rounded-2xl bg-blue-900 border border-blue-700 text-white hover:bg-blue-800 transition-colors flex items-center justify-center gap-2 text-sm font-medium">
                <Search className="w-4 h-4" /> Search New
              </button>
            </div>
            <button className="w-full py-3 rounded-2xl bg-red-900/80 border border-red-800 text-red-100 hover:bg-red-800 transition-colors flex items-center justify-center gap-2 text-sm font-semibold shadow-[0_12px_30px_rgba(239,68,68,0.25)]">
              <XCircle className="w-4 h-4" /> Disconnect Device
            </button>
          </div>
        </div>
      </div>
    </div>
  );
};

export default CardDeviceView;
