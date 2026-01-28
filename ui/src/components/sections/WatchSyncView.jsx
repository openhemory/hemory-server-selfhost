import React, { useState } from 'react';
import { Inspect } from '../atoms/ComponentInspector';
import { ArrowLeft, RefreshCw, Mic, CheckCircle2, Watch, Loader2, AlertCircle, Wifi } from 'lucide-react';

const WATCH_FILES = [
  { id: 1, name: 'rec_20251214_091957.wav', size: '97.1 MB', time: '2025/12/14, 11:07', status: '已导入' },
  { id: 2, name: 'rec_20251213_094413.wav', size: '39.2 MB', time: '2025/12/13, 12:35', status: '已导入' },
  { id: 3, name: 'rec_20251212_181901.wav', size: '1.3 MB', time: '2025/12/12, 18:20', status: '已导入' }
];

const WatchFilesView = ({ onBack }) => {
  const [isSyncing, setIsSyncing] = useState(false);
  const [syncError, setSyncError] = useState(null);
  const [isWatchConnected] = useState(true);

  const handleSync = () => {
    setIsSyncing(true);
    setSyncError(null);
    setTimeout(() => {
      setIsSyncing(false);
    }, 2000);
  };

  return (
    <div className="relative h-full w-full bg-black text-white overflow-hidden">
      {/* Background decorations */}
      <div className="absolute inset-0 pointer-events-none">
        <div className="absolute top-[-50px] right-[-50px] w-72 h-72 bg-blue-600/8 rounded-full blur-[100px]" />
        <div className="absolute bottom-1/3 left-[-100px] w-64 h-64 bg-purple-600/6 rounded-full blur-[80px]" />
      </div>

      <div className="relative z-10 h-full flex flex-col">
        {/* Header */}
        <div className="relative px-4 pt-6 pb-4 h-16 flex items-center">
          <Inspect name="BackButton" inline>
            <button onClick={onBack} className="w-10 h-10 rounded-full bg-white/5 border border-white/10 flex items-center justify-center text-gray-200 hover:bg-white/10 transition-colors">
              <ArrowLeft className="w-5 h-5" />
            </button>
          </Inspect>
          <div className="absolute inset-x-12 text-center pointer-events-none">
            <div className="text-sm font-semibold text-gray-100">手表文件同步</div>
          </div>
          <div className="flex-1" />
          <Inspect name="SyncButton" inline>
            <button 
              onClick={handleSync}
              disabled={isSyncing}
              className="w-10 h-10 rounded-full bg-white/5 border border-white/10 flex items-center justify-center text-gray-200 hover:bg-white/10 transition-colors disabled:opacity-50"
            >
              <RefreshCw className={`w-5 h-5 ${isSyncing ? 'animate-spin' : ''}`} />
            </button>
          </Inspect>
        </div>

        {/* Device Info Bar */}
        {isWatchConnected && (
          <div className="mx-4 mb-3 p-3 rounded-2xl bg-gradient-to-r from-purple-900/30 to-blue-900/30 border border-purple-500/20">
            <div className="flex items-center gap-3">
              <div className="w-10 h-10 rounded-xl bg-purple-600/20 border border-purple-500/30 flex items-center justify-center">
                <Watch className="w-5 h-5 text-purple-400" />
              </div>
              <div className="flex-1">
                <div className="text-white text-sm font-medium">Apple Watch</div>
                <div className="text-gray-400 text-xs flex items-center gap-2">
                  <span className="flex items-center gap-1">
                    <Wifi className="w-3 h-3" />
                    已连接
                  </span>
                  <span>·</span>
                  <span>3 个文件待同步</span>
                </div>
              </div>
              <div className="w-2 h-2 rounded-full bg-green-400 animate-pulse" />
            </div>
          </div>
        )}

        {/* Sync Status Bar */}
        {(isSyncing || syncError) && (
          <div className={`mx-4 mb-3 p-3 rounded-xl flex items-center gap-3 ${
            syncError 
              ? 'bg-red-900/30 border border-red-500/30' 
              : 'bg-blue-900/30 border border-blue-500/30'
          }`}>
            {isSyncing ? (
              <>
                <Loader2 className="w-4 h-4 text-blue-400 animate-spin" />
                <span className="text-blue-400 text-sm">同步中...</span>
              </>
            ) : syncError ? (
              <>
                <AlertCircle className="w-4 h-4 text-red-400" />
                <span className="text-red-400 text-sm">{syncError}</span>
              </>
            ) : null}
          </div>
        )}

        {/* File List */}
        <div className="flex-1 overflow-y-auto px-4 pb-6 space-y-3">
          {WATCH_FILES.map((file) => (
            <div key={file.id} className="bg-gradient-to-br from-gray-900 to-gray-900/80 border border-white/5 rounded-2xl p-4 flex items-center gap-4 shadow-[0_16px_60px_rgba(0,0,0,0.35)]">
              <div className="w-12 h-12 rounded-2xl bg-green-600/15 border border-green-500/30 flex items-center justify-center">
                <Mic className="w-6 h-6 text-green-400" />
              </div>
              <div className="flex-1 min-w-0">
                <div className="text-white font-semibold text-sm truncate">{file.name}</div>
                <div className="text-[11px] text-gray-400 mt-1 flex items-center gap-3">
                  <span>{file.size}</span>
                  <span className="text-gray-600">•</span>
                  <span>{file.time}</span>
                </div>
              </div>
              <div className="px-3 py-1 rounded-full bg-gray-800 border border-gray-700 text-[11px] text-gray-300 flex items-center gap-1">
                <CheckCircle2 className="w-4 h-4 text-green-400" />
                {file.status}
              </div>
            </div>
          ))}
        </div>
      </div>
    </div>
  );
};

export default WatchFilesView;
