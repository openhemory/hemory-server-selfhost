import React, { useState } from 'react';
import { Inspect } from '../atoms/ComponentInspector';
import { X, Crown, Mic, Smartphone, Watch, User, Settings, CreditCard, HelpCircle, ChevronRight } from 'lucide-react';

const Sidebar = ({ isOpen, onClose, onLogout, onOpenWatchFiles, onOpenCardDevice }) => {
  const [device, setDevice] = useState('card');
  return (
    <>
      <div className={`absolute inset-0 bg-black/60 backdrop-blur-sm z-50 transition-opacity duration-500 ${isOpen ? 'opacity-100' : 'opacity-0 pointer-events-none'}`} onClick={onClose} />
      <div className={`absolute top-0 bottom-0 left-0 w-[85%] max-w-xs bg-gray-900 border-r border-gray-800 z-[60] transform transition-transform duration-500 cubic-bezier(0.32, 0.72, 0, 1) ${isOpen ? 'translate-x-0' : '-translate-x-full'} shadow-2xl flex flex-col`}>
        <div className="p-6 pb-2 pt-12 bg-gradient-to-b from-gray-800/50 to-transparent">
          <div className="flex justify-between items-start mb-6">
            <div className="relative">
              <div className="w-20 h-20 rounded-full bg-gradient-to-tr from-blue-500 to-purple-600 p-[2px] shadow-xl">
                <div className="w-full h-full rounded-full bg-gray-900 flex items-center justify-center overflow-hidden">
                  <img src="https://images.unsplash.com/photo-1535713875002-d1d0cf377fde?q=80&w=200&auto=format&fit=crop" alt="User" className="w-full h-full object-cover opacity-90 hover:opacity-100 transition-opacity" />
                </div>
              </div>
              <div className="absolute -bottom-1 -right-1 bg-gray-900 rounded-full p-1 border border-gray-700">
                <div className="bg-green-500 w-3 h-3 rounded-full border border-gray-900" />
              </div>
            </div>
            <Inspect name="CloseButton" inline>
              <button onClick={onClose} className="p-2 rounded-full hover:bg-white/10 text-gray-400 hover:text-white transition-colors">
                <X className="w-6 h-6" />
              </button>
            </Inspect>
          </div>
          <div>
            <h2 className="text-2xl font-bold text-white tracking-tight mb-1">Alex Chen</h2>
            <div className="flex items-center space-x-2">
              <span className="px-2 py-0.5 bg-gradient-to-r from-blue-600/80 to-purple-600/80 rounded text-[10px] font-bold text-white flex items-center border border-white/10 shadow-lg">
                <Crown className="w-3 h-3 mr-1 text-yellow-300 fill-yellow-300" /> PRO
              </span>
              <span className="text-xs text-gray-500">ID: 8829_XP</span>
            </div>
          </div>
        </div>
        <div className="px-6 py-4 flex justify-between border-b border-gray-800/50">
          <div className="text-center">
            <div className="text-lg font-bold text-white">156</div>
            <div className="text-[10px] text-gray-500 uppercase tracking-wider">会话</div>
          </div>
          <div className="w-[1px] bg-gray-800" />
          <div className="text-center">
            <div className="text-lg font-bold text-white">42h</div>
            <div className="text-[10px] text-gray-500 uppercase tracking-wider">时长</div>
          </div>
          <div className="w-[1px] bg-gray-800" />
          <div className="text-center">
            <div className="text-lg font-bold text-blue-400">62%</div>
            <div className="text-[10px] text-gray-500 uppercase tracking-wider">额度使用</div>
          </div>
        </div>
        <div className="flex-1 overflow-y-auto px-4 py-4 space-y-6 no-scrollbar">
          <div className="p-1">
            <div className="flex justify-between items-center mb-2 px-3">
              <span className="text-xs font-bold text-gray-400 uppercase flex items-center">
                <Mic className="w-3 h-3 mr-1.5" /> 优先录音设备
              </span>
            </div>
            <div className="space-y-2">
              <Inspect name="RecordingCardButton" block>
                <button
                  onClick={() => {
                    setDevice('card');
                    onOpenCardDevice && onOpenCardDevice();
                  }}
                  className={`w-full flex items-center justify-between px-3 py-3 rounded-xl transition-all ${device === 'card' ? 'bg-blue-600/15 text-white shadow-[0_0_10px_rgba(59,130,246,0.25)]' : 'bg-transparent text-gray-300 hover:bg-gray-800/60'}`}
                >
                  <div className="flex items-center gap-3">
                    <Mic className={`w-4 h-4 ${device === 'card' ? 'text-blue-300' : 'text-gray-500'}`} />
                    <div className="text-sm font-medium">录音卡</div>
                  </div>
                  <div className="flex items-center gap-2 text-xs text-gray-500">
                    {device === 'card' && <span>已选</span>}
                    <ChevronRight className="w-4 h-4 text-gray-600" />
                  </div>
                </button>
              </Inspect>
              <Inspect name="PhoneButton" block>
                <button
                  onClick={() => setDevice('phone')}
                  className={`w-full flex items-center justify-between px-3 py-3 rounded-xl transition-all ${device === 'phone' ? 'bg-blue-600/15 text-white shadow-[0_0_10px_rgba(59,130,246,0.25)]' : 'bg-transparent text-gray-300 hover:bg-gray-800/60'}`}
                >
                  <div className="flex items-center gap-3">
                    <Smartphone className={`w-4 h-4 ${device === 'phone' ? 'text-blue-300' : 'text-gray-500'}`} />
                    <div className="text-sm font-medium">手机</div>
                  </div>
                  <div className="flex items-center gap-2 text-xs text-gray-500">
                    {device === 'phone' && <span>已选</span>}
                    <ChevronRight className="w-4 h-4 text-gray-600" />
                  </div>
                </button>
              </Inspect>
              <Inspect name="WatchButton" block>
                <button
                  onClick={() => {
                    setDevice('watch');
                    onOpenWatchFiles && onOpenWatchFiles();
                  }}
                  className={`w-full flex items-center justify-between px-3 py-3 rounded-xl transition-all ${device === 'watch' ? 'bg-blue-600/15 text-white shadow-[0_0_10px_rgba(59,130,246,0.25)]' : 'bg-transparent text-gray-300 hover:bg-gray-800/60'}`}
                >
                  <div className="flex items-center gap-3">
                    <Watch className={`w-4 h-4 ${device === 'watch' ? 'text-blue-300' : 'text-gray-500'}`} />
                    <div className="text-sm font-medium">手表</div>
                  </div>
                  <div className="flex items-center gap-2 text-xs text-gray-500">
                    {device === 'watch' && <span>已选</span>}
                    <ChevronRight className="w-4 h-4 text-gray-600" />
                  </div>
                </button>
              </Inspect>
            </div>
          </div>
          <div className="space-y-1">
            <div className="px-2 pb-1 text-[10px] font-bold text-gray-600 uppercase tracking-wider">账户与设置</div>
            <Inspect name="ProfileMenuItem" block>
              <button className="w-full flex items-center justify-between p-3 rounded-xl hover:bg-gray-800 text-gray-300 hover:text-white transition-colors group">
                <div className="flex items-center"><User className="w-5 h-5 mr-3 text-gray-500 group-hover:text-blue-400 transition-colors" /> 个人资料</div>
                <ChevronRight className="w-4 h-4 text-gray-700 group-hover:text-gray-500" />
              </button>
            </Inspect>
            <Inspect name="SettingsMenuItem" block>
              <button className="w-full flex items-center justify-between p-3 rounded-xl hover:bg-gray-800 text-gray-300 hover:text-white transition-colors group">
                <div className="flex items-center"><Settings className="w-5 h-5 mr-3 text-gray-500 group-hover:text-blue-400 transition-colors" /> 通用设置</div>
                <ChevronRight className="w-4 h-4 text-gray-700 group-hover:text-gray-500" />
              </button>
            </Inspect>
            <Inspect name="SubscriptionMenuItem" block>
              <button className="w-full flex items-center justify-between p-3 rounded-xl hover:bg-gray-800 text-gray-300 hover:text-white transition-colors group">
                <div className="flex items-center"><CreditCard className="w-5 h-5 mr-3 text-gray-500 group-hover:text-blue-400 transition-colors" /> 订阅管理</div>
                <ChevronRight className="w-4 h-4 text-gray-700 group-hover:text-gray-500" />
              </button>
            </Inspect>
          </div>
          <div className="space-y-1">
            <div className="px-2 pb-1 text-[10px] font-bold text-gray-600 uppercase tracking-wider">其他</div>
            <Inspect name="HelpMenuItem" block>
              <button className="w-full flex items-center justify-between p-3 rounded-xl hover:bg-gray-800 text-gray-300 hover:text-white transition-colors group">
                <div className="flex items-center"><HelpCircle className="w-5 h-5 mr-3 text-gray-500 group-hover:text-orange-400 transition-colors" /> 帮助与反馈</div>
                <ChevronRight className="w-4 h-4 text-gray-700 group-hover:text-gray-500" />
              </button>
            </Inspect>
          </div>
        </div>
        <div className="p-6 border-t border-gray-800 bg-gray-900">
          <div className="text-center">
            <p className="text-[10px] text-gray-500">Hemory v2.0.4 (Build 392)</p>
          </div>
        </div>
      </div>
    </>
  );
};

export default Sidebar;
