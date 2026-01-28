import React, { useState } from 'react';
import { ChevronLeft, ChevronRight, Crown, Mic, Watch, Smartphone, Cloud, HardDrive, Calendar, Bell, Shield, HelpCircle, LogOut, CheckCircle, AlertTriangle, Loader2 } from 'lucide-react';

const SettingsRow = ({ icon: Icon, iconColor, title, subtitle, trailing, onClick }) => (
  <button 
    onClick={onClick}
    className="w-full flex items-center justify-between p-4 hover:bg-gray-800/50 transition-colors"
  >
    <div className="flex items-center gap-3">
      <div className={`w-9 h-9 rounded-xl flex items-center justify-center ${iconColor}`}>
        <Icon className="w-5 h-5 text-white" />
      </div>
      <div className="text-left">
        <div className="text-white text-sm font-medium">{title}</div>
        {subtitle && <div className="text-gray-500 text-xs mt-0.5">{subtitle}</div>}
      </div>
    </div>
    {trailing || <ChevronRight className="w-4 h-4 text-gray-600" />}
  </button>
);

const SyncStatus = {
  synced: { icon: CheckCircle, color: 'text-green-400', text: '已同步' },
  syncing: { icon: Loader2, color: 'text-blue-400', text: '同步中...' },
  conflict: { icon: AlertTriangle, color: 'text-yellow-400', text: '有冲突' },
};

const SettingsView = ({ onBack, onOpenWatchFiles, onOpenCardDevice }) => {
  const [syncStatus] = useState('synced');
  const [conflictCount] = useState(0);
  const status = SyncStatus[syncStatus];
  const StatusIcon = status.icon;

  return (
    <div className="relative h-full w-full bg-black flex flex-col">
      {/* Background decorations */}
      <div className="absolute inset-0 pointer-events-none">
        <div className="absolute top-0 right-0 w-64 h-64 bg-blue-600/10 rounded-full blur-[100px]" />
        <div className="absolute bottom-1/3 left-[-50px] w-80 h-80 bg-purple-600/10 rounded-full blur-[120px]" />
      </div>

      {/* Header */}
      <div className="relative z-10 flex items-center justify-between px-4 py-4 pt-12">
        <button onClick={onBack} className="w-10 h-10 rounded-full bg-white/10 border border-white/20 flex items-center justify-center text-white">
          <ChevronLeft className="w-5 h-5" />
        </button>
        <h1 className="text-white font-bold text-lg">设置</h1>
        <div className="w-10" />
      </div>

      {/* Content */}
      <div className="flex-1 overflow-y-auto px-4 pb-8 space-y-6 relative z-10">
        {/* Account Section */}
        <div className="bg-gray-900/80 border border-gray-800 rounded-2xl p-4">
          <div className="flex items-center gap-4">
            <div className="w-16 h-16 rounded-full bg-gradient-to-br from-blue-500 to-purple-600 flex items-center justify-center text-white text-2xl font-bold">
              A
            </div>
            <div className="flex-1">
              <div className="flex items-center gap-2">
                <span className="text-white font-bold text-lg">Alex Chen</span>
                <span className="px-2 py-0.5 bg-gradient-to-r from-blue-600 to-purple-600 rounded text-[10px] font-bold text-white flex items-center gap-1">
                  <Crown className="w-3 h-3 text-yellow-300 fill-yellow-300" />
                  PRO
                </span>
              </div>
              <div className="text-gray-500 text-sm">alex@example.com</div>
            </div>
            <ChevronRight className="w-4 h-4 text-gray-600" />
          </div>
        </div>

        {/* Device Section */}
        <div className="space-y-2">
          <div className="text-xs text-gray-500 font-medium px-1">设备</div>
          <div className="bg-gray-900/80 border border-gray-800 rounded-2xl overflow-hidden divide-y divide-gray-800">
            <SettingsRow 
              icon={Mic} 
              iconColor="bg-blue-600" 
              title="蓝牙录音卡" 
              subtitle="已连接 · 电量 85%"
              onClick={onOpenCardDevice}
            />
            <SettingsRow 
              icon={Watch} 
              iconColor="bg-purple-600" 
              title="Apple Watch" 
              subtitle="已配对"
              onClick={onOpenWatchFiles}
            />
            <SettingsRow 
              icon={Smartphone} 
              iconColor="bg-green-600" 
              title="iPhone" 
              subtitle="本机录音"
            />
          </div>
        </div>

        {/* Data Section */}
        <div className="space-y-2">
          <div className="text-xs text-gray-500 font-medium px-1">数据</div>
          <div className="bg-gray-900/80 border border-gray-800 rounded-2xl overflow-hidden divide-y divide-gray-800">
            <SettingsRow 
              icon={Cloud} 
              iconColor="bg-blue-600" 
              title="iCloud 同步"
              trailing={
                <div className="flex items-center gap-2">
                  <StatusIcon className={`w-4 h-4 ${status.color} ${syncStatus === 'syncing' ? 'animate-spin' : ''}`} />
                  <span className={`text-xs ${status.color}`}>{status.text}</span>
                  {conflictCount > 0 && (
                    <span className="px-2 py-0.5 bg-yellow-500/20 text-yellow-400 text-xs rounded-full">
                      {conflictCount}
                    </span>
                  )}
                </div>
              }
            />
            <SettingsRow 
              icon={HardDrive} 
              iconColor="bg-green-600" 
              title="备份与恢复" 
              subtitle="上次备份: 3天前"
            />
          </div>
        </div>

        {/* Calendar Section */}
        <div className="space-y-2">
          <div className="text-xs text-gray-500 font-medium px-1">日历</div>
          <div className="bg-gray-900/80 border border-gray-800 rounded-2xl overflow-hidden divide-y divide-gray-800">
            <SettingsRow 
              icon={Calendar} 
              iconColor="bg-orange-600" 
              title="日历源管理" 
              subtitle="iCloud 日历 · 4个"
            />
          </div>
        </div>

        {/* Other Section */}
        <div className="space-y-2">
          <div className="text-xs text-gray-500 font-medium px-1">其他</div>
          <div className="bg-gray-900/80 border border-gray-800 rounded-2xl overflow-hidden divide-y divide-gray-800">
            <SettingsRow icon={Bell} iconColor="bg-red-600" title="通知设置" />
            <SettingsRow icon={Shield} iconColor="bg-indigo-600" title="隐私与安全" />
            <SettingsRow icon={HelpCircle} iconColor="bg-gray-600" title="帮助与反馈" />
          </div>
        </div>

        {/* Logout Button */}
        <button className="w-full py-3 rounded-2xl bg-red-900/50 border border-red-800 text-red-400 font-medium flex items-center justify-center gap-2 hover:bg-red-900/70 transition-colors">
          <LogOut className="w-4 h-4" />
          退出登录
        </button>
      </div>
    </div>
  );
};

export default SettingsView;
