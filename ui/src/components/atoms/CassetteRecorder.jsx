import React from 'react';

const CassetteRecorder = () => (
  <div className="w-full h-[100px] bg-gradient-to-br from-gray-800 to-gray-900 border-2 border-gray-700/50 rounded-2xl flex items-center justify-between px-6 relative overflow-hidden mb-6 animate-in slide-in-from-top duration-500 shadow-2xl shadow-red-900/10 group">
    <div className="absolute inset-0 opacity-10 bg-[url('https://www.transparenttextures.com/patterns/carbon-fibre.png')]" />
    <div className="flex-1 mx-4 h-14 bg-black/60 rounded-xl border border-gray-700/50 flex flex-col items-center justify-center overflow-hidden px-4 relative backdrop-blur-sm shadow-inner">
      <div className="absolute top-1 right-2 text-[8px] text-red-500 font-mono animate-pulse">REC</div>
      <div className="flex items-center space-x-1 h-8">
        {[...Array(16)].map((_, i) => (
          <div
            key={i}
            className="w-1 bg-gradient-to-t from-red-600 to-red-400 rounded-full"
            style={{ height: `${Math.max(10, Math.random() * 100)}%`, animation: `pulse 0.${5 + (i % 3)}s ease-in-out infinite alternate` }}
          />
        ))}
      </div>
    </div>
  </div>
);

export default CassetteRecorder;
