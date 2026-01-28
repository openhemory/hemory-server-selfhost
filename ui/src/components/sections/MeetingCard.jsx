import React from 'react';
import { Sparkles, Hash, ChevronRight, Clock, Edit2, Trash2, Share, Zap, Mic, Calendar } from 'lucide-react';
import RhythmVisualizer from '../atoms/RhythmVisualizer';
import SpeakerDistribution from '../atoms/SpeakerDistribution';
import TypeBadge from '../atoms/TypeBadge';
import { parseDuration } from '../../utils/format';

const MeetingCard = ({ rec, onClick, onTopicClick, onHotspotClick, onSpeakerClick, onDelete, onShare, onEdit }) => {
  const durationMins = parseDuration(rec.duration);
  const isShort = durationMins > 0 && durationMins < 15;
  const isLong = durationMins > 60;
  const isChat = rec.category === "闲聊";
  const isScheduled = rec.type === 'Scheduled';
  const repeatLabel = rec.repeatDays && rec.repeatDays.length > 0 ? rec.repeatDays.join('、') : null;
  const computeHotspotIndices = () => {
    const energy = rec.energy || [];
    if (rec.hotspots && rec.hotspots > 0 && energy.length > 0) {
      const indexed = energy.map((v, idx) => ({ v, idx }));
      indexed.sort((a, b) => b.v - a.v);
      return indexed.slice(0, rec.hotspots).map((i) => i.idx);
    }
    // fallback：能量值大于 85
    return energy.map((v, idx) => ({ v, idx })).filter((x) => x.v > 85).map((x) => x.idx);
  };
  const hotspotIndices = computeHotspotIndices();
  const handleHotspotClickInternal = () => {
    const content =
      rec.hotspotContent ||
      {
        topic: rec.title || '高光时刻',
        summary: '该时刻暂无预设文案，点击生成的占位内容。',
        points: [{ type: 'support', text: '自动标记的高光时刻，后续可替换为真实数据。' }]
      };
    onHotspotClick && onHotspotClick(content);
  };

  const renderTopTag = () => {
    if (isChat) {
      return (
        <div className="inline-flex items-center bg-indigo-500/10 border border-indigo-500/20 rounded-full px-2 py-0.5 mb-2 transition-colors w-fit">
          <span className="text-indigo-400 mr-1"><Sparkles className="w-3 h-3" /></span>
          <span className="text-[10px] font-bold text-indigo-200 uppercase tracking-wide">Free Flow</span>
        </div>
      );
    }
    if (rec.project) {
      return (
        <div
          onClick={(e) => {
            if (onTopicClick) {
              e.stopPropagation();
              onTopicClick(rec.project);
            }
          }}
          className={`inline-flex items-center bg-gradient-to-r from-orange-500/20 to-pink-500/20 border border-orange-500/30 rounded-full px-2 py-0.5 mb-2 transition-colors group/tag ${onTopicClick ? 'cursor-pointer hover:bg-orange-500/30' : 'cursor-default'} w-fit`}
        >
          <Hash className="w-3 h-3 text-orange-400 mr-1.5" />
          <span className="text-[10px] font-bold text-orange-200 group-hover/tag:text-white transition-colors uppercase tracking-wide">{rec.project}</span>
          {onTopicClick && <ChevronRight className="w-3 h-3 text-orange-500/50 ml-1 group-hover/tag:text-orange-400" />}
        </div>
      );
    }
    return null;
  };

  if (isScheduled) {
    return (
      <div className="bg-gray-800/40 border border-dashed border-gray-600/50 p-5 rounded-2xl hover:bg-gray-800/60 transition-all group relative">
        <div className="flex justify-between items-start mb-2">
          <div className="flex flex-col">
            <div className="flex items-center gap-2 mb-2 flex-wrap">
              <TypeBadge type="Scheduled" />
              <span className="text-xs text-gray-400 flex items-center"><Clock className="w-3 h-3 mr-1" />{rec.time}</span>
              {repeatLabel && <span className="text-[10px] px-2 py-0.5 rounded-full bg-gray-700 text-gray-200 border border-gray-600">{repeatLabel}</span>}
            </div>
            <h3 className="text-white font-bold text-lg leading-tight group-hover:text-blue-300 transition-colors">{rec.title}</h3>
          </div>
          <div className="flex items-center gap-1">
            {onEdit && <button onClick={(e) => { e.stopPropagation(); onEdit(rec); }} className="p-2 rounded-full hover:bg-blue-900/30 text-gray-500 hover:text-blue-400 transition-colors"><Edit2 className="w-4 h-4" /></button>}
            {onDelete && <button onClick={(e) => { e.stopPropagation(); onDelete(rec.id); }} className="p-2 rounded-full hover:bg-red-900/30 text-gray-500 hover:text-red-400 transition-colors"><Trash2 className="w-4 h-4" /></button>}
          </div>
        </div>
        <div className="mt-3 flex items-center text-xs text-gray-500 gap-3 flex-wrap">
          {rec.autoRecord ? (
            <span className="inline-flex items-center px-2 py-1 rounded-full bg-red-500/10 text-red-300 border border-red-500/30">
              <Mic className="w-3 h-3 mr-1.5 text-red-400" />
              设备自动录音已开启
            </span>
          ) : (
            <span className="inline-flex items-center px-2 py-1 rounded-full bg-gray-800 text-gray-400 border border-gray-700">
              <Calendar className="w-3 h-3 mr-1.5" />
              会议开始前 5 分钟提醒
            </span>
          )}
        </div>
      </div>
    );
  }

  if (isShort) {
    return (
      <div
        onClick={onClick}
        className="bg-gray-800/60 backdrop-blur-md border border-gray-700/50 p-4 rounded-2xl hover:bg-gray-800 transition-all cursor-pointer group hover:border-blue-500/30 relative flex flex-col"
      >
        {onShare && <button onClick={(e) => { e.stopPropagation(); onShare(rec); }} className="absolute top-4 right-4 p-1.5 rounded-full bg-gray-800 hover:bg-gray-700 text-gray-400 hover:text-white border border-gray-700 hover:border-gray-600 transition-all z-20 shadow-lg opacity-0 group-hover:opacity-100"><Share className="w-3.5 h-3.5" /></button>}
        {renderTopTag()}
        <div className="flex justify-between items-start">
          <div>
            <div className="flex items-center gap-2 mb-1 text-[10px] text-gray-400">
              {isChat ? <span className="text-indigo-400 font-bold">Casual</span> : <TypeBadge type={rec.type} />}
              <span>{rec.date}</span>
            </div>
            <h3 className="text-white font-bold text-sm leading-tight group-hover:text-blue-300 transition-colors">{rec.title}</h3>
          </div>
          <span className="text-xs font-mono text-gray-400 px-2 py-1 ml-2 whitespace-nowrap flex items-center self-start">{rec.duration}</span>
        </div>
      </div>
    );
  }

  if (isChat) {
    const chatTopics = rec.keywords?.length ? rec.keywords.slice(0, 4) : ['电影推荐', '热门节目', '书籍摘录'];
    return (
      <div
        onClick={onClick}
        className="bg-gradient-to-br from-indigo-900/30 to-purple-900/30 backdrop-blur-md border border-indigo-500/20 p-5 rounded-2xl hover:border-indigo-500/50 transition-all cursor-pointer group relative overflow-hidden"
      >
        {onShare && <button onClick={(e) => { e.stopPropagation(); onShare(rec); }} className="absolute top-5 right-5 p-1.5 rounded-full bg-indigo-900/50 hover:bg-indigo-800 text-indigo-300 hover:text-white border border-indigo-500/30 transition-all z-20 shadow-lg"><Share className="w-3.5 h-3.5" /></button>}
        <div className="absolute top-0 right-0 w-32 h-32 bg-indigo-500/10 rounded-full blur-3xl -mr-10 -mt-10 pointer-events-none" />
        <div className="flex justify-between items-start mb-2">
          <div>
            <div className="flex items-center gap-2 mb-1">
              <span className="px-2 py-0.5 rounded text-[10px] uppercase font-bold border border-indigo-500/20 text-indigo-300 bg-indigo-500/5">Free Flow</span>
              <span className="text-xs text-indigo-200/50">{rec.date}</span>
            </div>
            <h3 className="text-white font-bold text-lg leading-tight group-hover:text-indigo-300 transition-colors">{rec.title}</h3>
          </div>
        </div>
        <div className="flex flex-wrap justify-center gap-3 mt-4 mb-2 w-full">
          {rec.mainSpeakers.slice(0, 4).map((s, i) => (
            <div key={i} className="flex flex-col items-center gap-1">
              <div className={`w-12 h-12 rounded-full border-2 border-indigo-900 ${s.color} flex items-center justify-center text-sm text-white font-bold shadow-md`}>
                {s.name[0]}
              </div>
              <span className="text-[10px] text-indigo-100 truncate max-w-[4rem] text-center">{s.name}</span>
            </div>
          ))}
        </div>
        <div className="flex items-center justify-between mt-2">
          <div className="flex flex-wrap gap-2">
            {chatTopics.map((tag, idx) => (
              <span key={idx} className="px-2.5 py-1 rounded-full text-[10px] border border-indigo-500/20 text-indigo-100 bg-indigo-500/10">
                #{tag}
              </span>
            ))}
          </div>
          <span className="text-xs font-mono text-indigo-100 px-2 py-1">{rec.duration}</span>
        </div>
      </div>
    );
  }

  return (
    <div
      onClick={onClick}
      className="bg-gray-800/60 backdrop-blur-md border border-gray-700/50 p-5 rounded-2xl hover:bg-gray-800 transition-all cursor-pointer group hover:border-blue-500/30 relative flex flex-col"
    >
      {onShare && <button onClick={(e) => { e.stopPropagation(); onShare(rec); }} className="absolute top-5 right-5 p-1.5 rounded-full bg-gray-800 hover:bg-gray-700 text-gray-400 hover:text-white border border-gray-700 hover:border-gray-600 transition-all z-20 shadow-lg"><Share className="w-3.5 h-3.5" /></button>}
      {renderTopTag()}
        <div className="flex justify-between items-start mb-3">
          <div>
            <div className="flex items-center gap-2 mb-1">
              <TypeBadge type={rec.type} />
              <span className="text-xs text-gray-400">{rec.date}</span>
            </div>
            <h3 className="text-white font-bold text-lg leading-tight group-hover:text-blue-300 transition-colors">{rec.title}</h3>
          </div>
        </div>
      <div className="mb-4">
        <div className="flex justify-start items-center text-[10px] text-red-400 font-bold mb-1 uppercase tracking-wider">
          <Zap className="w-3 h-3 mr-1.5" /> {hotspotIndices.length} 个高能时刻
        </div>
        <RhythmVisualizer data={rec.energy} sentiment={rec.sentiment} hotspotIndices={hotspotIndices} onHotspotClick={handleHotspotClickInternal} />
      </div>
        <div className="flex items-end justify-between gap-3">
          <div className="flex-1">
            <SpeakerDistribution speakers={rec.mainSpeakers} onSpeakerClick={onSpeakerClick} />
          </div>
          <span className="text-xs font-mono text-gray-400 px-2 py-1 h-fit">{rec.duration}</span>
        </div>
      {isLong && rec.coreTakeaways && (
        <div className="mt-5 pt-4 border-t border-gray-700/50 animate-in fade-in slide-in-from-bottom">
          <div className="space-y-2">
            {rec.coreTakeaways.slice(0, 3).map((point, idx) => (
              <div
                key={idx}
                className="bg-black/20 rounded-lg p-2.5 flex items-start border border-white/5 hover:bg-black/30 transition-colors"
              >
                <div className="w-1 h-1 bg-blue-500 rounded-full mt-1.5 mr-2 shrink-0" />
                <p className="text-xs text-gray-300 leading-snug">{point}</p>
              </div>
            ))}
          </div>
        </div>
      )}
    </div>
  );
};

export default MeetingCard;
