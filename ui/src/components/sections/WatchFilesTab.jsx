import React from 'react';
import { ArrowLeft, RefreshCw, Mic, CheckCircle2 } from 'lucide-react';

const WATCH_FILES = [
  { id: 1, name: 'rec_20251214_091957.wav', size: '97.1 MB', time: '2025/12/14, 11:07', status: '已导入' },
  { id: 2, name: 'rec_20251213_094413.wav', size: '39.2 MB', time: '2025/12/13, 12:35', status: '已导入' },
  { id: 3, name: 'rec_20251212_181901.wav', size: '1.3 MB', time: '2025/12/12, 18:20', status: '已导入' }
];

const WatchFilesView = ({ onBack }) => {
  return (
    <div className="relative h-full w-full bg-black text-white overflow-hidden">
      <div className="absolute inset-0 pointer-events-none opacity-20" style={{ backgroundImage: "radial-gradient(circle at 20% 20%, rgba(96,165,250,0.1), transparent 25%), radial-gradient(circle at 80% 0%, rgba(167,139,250,0.08), transparent 28%)" }} />
      <div className="relative z-10 h-full flex flex-col">
        <div className="relative px-4 pt-6 pb-4 h-16 flex items-center">
          <button onClick={onBack} className="w-10 h-10 rounded-full bg-white/5 border border-white/10 flex items-center justify-center text-gray-200 hover:bg-white/10 transition-colors">
            <ArrowLeft className="w-5 h-5" />
          </button>
          <div className="absolute inset-x-12 text-center pointer-events-none">
            <div className="text-sm font-semibold text-gray-100">Watch Files</div>
          </div>
          <div className="flex-1" />
          <button className="w-10 h-10 rounded-full bg-white/5 border border-white/10 flex items-center justify-center text-gray-200 hover:bg-white/10 transition-colors">
            <RefreshCw className="w-5 h-5" />
          </button>
        </div>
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
