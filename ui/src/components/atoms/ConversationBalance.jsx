import React from 'react';

const ConversationBalance = ({ speakers, onSpeakerClick }) => {
  return (
    <div className="mt-4 mb-2">
      <div className="flex items-center justify-center space-x-6 mb-3">
        {speakers &&
          speakers.length > 0 &&
          speakers.slice(0, 2).map((s, i) => (
            <div
              key={i}
              className="flex flex-col items-center group cursor-pointer"
              onClick={(e) => {
                e.stopPropagation();
                onSpeakerClick && onSpeakerClick(s);
              }}
            >
              <div
                className={`w-14 h-14 rounded-full border-2 border-white/10 ${s.color} flex items-center justify-center text-xl font-bold text-white shadow-xl group-hover:scale-110 transition-transform relative`}
              >
                {s.name[0]}
                <div className="absolute -bottom-1 -right-1 w-5 h-5 bg-gray-900 rounded-full flex items-center justify-center border border-gray-700">
                  <div className={`w-2.5 h-2.5 rounded-full ${s.percent > 40 ? 'bg-green-500 animate-pulse' : 'bg-gray-500'}`} />
                </div>
              </div>
              <span className="mt-2 text-xs font-bold text-white/90">{s.name}</span>
              <span className="text-[10px] text-white/50">{s.percent}% 占比</span>
            </div>
          ))}
      </div>
      <div className="h-1.5 w-full bg-gray-700/50 rounded-full overflow-hidden flex items-center relative">
        <div className="absolute inset-0 bg-gradient-to-r from-transparent via-white/10 to-transparent animate-[shimmer_2s_infinite]" />
        {speakers && speakers.length > 0 && speakers.map((s, i) => <div key={i} style={{ width: `${s.percent}%` }} className={`h-full ${s.color} opacity-80`} />)}
      </div>
      <div className="flex justify-between items-center mt-1.5">
        <span className="text-[10px] text-gray-400">互动平衡度</span>
        <span className="text-[10px] text-white font-mono">High Synergy</span>
      </div>
    </div>
  );
};

export default ConversationBalance;
