import React from 'react';

const SpeakerDistribution = ({ speakers, onSpeakerClick }) => (
  <div className="flex items-center space-x-2 text-xs text-gray-400 mt-3">
    <div className="flex space-x-1">
      {speakers &&
        speakers.length > 0 &&
        speakers.slice(0, 4).map((s, i) => (
          <div
            key={i}
            onClick={(e) => {
              e.stopPropagation();
              onSpeakerClick && onSpeakerClick(s);
            }}
            className={`w-6 h-6 rounded-full border border-gray-800 flex items-center justify-center text-[8px] text-white font-bold ${s.color} cursor-pointer hover:scale-110 hover:shadow-lg transition-transform`}
          >
            {s.name[0]}
          </div>
        ))}
    </div>
    <div className="flex-1 flex h-1.5 bg-gray-800 rounded-full overflow-hidden">
      {speakers && speakers.length > 0 && speakers.map((s, i) => <div key={i} style={{ width: `${s.percent}%` }} className={s.color} />)}
    </div>
  </div>
);

export default SpeakerDistribution;
