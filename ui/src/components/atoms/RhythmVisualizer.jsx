import React from 'react';

const RhythmVisualizer = ({ data, sentiment, hotspotIndices = [], onHotspotClick }) => {
  const max = Math.max(...data);
  return (
    <div className="flex items-end space-x-[2px] h-12 w-full mt-6">
      {data.map((val, i) => {
        const height = (val / max) * 100;
        const isHotspot = hotspotIndices.includes(i);
        return (
          <div
            key={i}
            onClick={(e) => {
              if (isHotspot && onHotspotClick) {
                e.stopPropagation();
                onHotspotClick();
              }
            }}
            className={`flex-1 rounded-t-sm transition-all duration-500 relative group/bar ${isHotspot ? 'bg-red-400 shadow-[0_0_8px_rgba(248,113,113,0.6)] cursor-pointer hover:bg-red-300 hover:scale-y-110' : 'bg-gray-700/50'}`}
            style={{ height: `${height}%` }}
          >
            {isHotspot && onHotspotClick && (
              <div className="absolute bottom-full left-1/2 -translate-x-1/2 mb-1 opacity-0 group-hover/bar:opacity-100 transition-opacity pointer-events-none">
                <div className="bg-red-500 text-white text-[8px] px-1 py-0.5 rounded whitespace-nowrap">点击查看</div>
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
};

export default RhythmVisualizer;
