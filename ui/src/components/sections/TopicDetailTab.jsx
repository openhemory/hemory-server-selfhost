import React, { useMemo } from 'react';
import { FileText, Zap, ChevronLeft } from 'lucide-react';
import { RECENT_RECORDINGS } from '../../data/recordings';
import TypeBadge from '../atoms/TypeBadge';

const TopicDetailView = ({ topic, onBack, onMeetingClick }) => {
  const filteredMeetings = RECENT_RECORDINGS.filter((r) => r.project === topic.title || (r.topicId && r.topicId === topic.id));
  const meetingCount = filteredMeetings.length;
  const isPeople = topic.type === 'people';
  const keyMeetings = useMemo(() => filteredMeetings.slice(0, 2).map((m) => m.id), [filteredMeetings]);
  const keyDecisions = useMemo(() => {
    const items = [];
    filteredMeetings.forEach((m) => {
      m.hotspotContent?.points?.forEach((p) => {
        if (items.length < 4) items.push(p.text || '关键结论待补充');
      });
    });
    return items.length ? items : ['暂无汇总，待添加决策。'];
  }, [filteredMeetings]);
  const contributions = useMemo(() => {
    if (!isPeople) return [];
    const speakers = topic.topSpeakers?.length ? topic.topSpeakers : [{ name: 'Alex', role: 'PM', color: 'bg-blue-500' }];
    return speakers.map((s, idx) => ({
      ...s,
      impact: `${20 + idx * 15}%`,
      highlight: `${s.name} 最近的高光发言引导了团队讨论，促进了与您的互动频次提升。`
    }));
  }, [isPeople, topic.topSpeakers]);
  const peopleSubtitle = useMemo(() => {
    if (!isPeople) return topic.description;
    const names = (topic.topSpeakers || []).map((s) => s.name).join('、') || '多位成员';
    return `评估 ${names} 近期的活跃表现与精彩观点，并观察与您之间的互动频率、协作默契与正向反馈。`;
  }, [isPeople, topic.description, topic.topSpeakers]);
  const baseGradient =
    topic.id === 2
      ? 'from-purple-600 via-indigo-600'
      : topic.id === 4
        ? 'from-orange-500 via-red-500'
        : topic.color.replace(/to-[^ ]+/g, '').trim();
  const headerGradient = `${baseGradient} to-gray-950`;
  return (
    <div className="relative h-full w-full bg-gray-950 flex flex-col">
      <div className={`relative p-4 pb-9 bg-gradient-to-b ${headerGradient}`}>
        <div className="absolute inset-0 bg-[url('https://www.transparenttextures.com/patterns/carbon-fibre.png')] opacity-20 mix-blend-overlay" />
        <div className="relative z-10 flex items-center justify-between mb-3">
          <button
            onClick={onBack}
            className="p-2 rounded-full bg-black/25 hover:bg-black/35 text-white transition-colors backdrop-blur-md border border-white/10"
          >
            <ChevronLeft className="w-4 h-4" />
          </button>
        </div>
        <div className="relative z-10 space-y-4">
          <div className="flex items-center justify-between gap-3">
            <div className="space-y-1">
              <span className="bg-white/20 text-white text-[11px] font-semibold px-3 py-1 rounded-full border border-white/30 inline-block">
                {topic.type}
              </span>
              <h1 className="text-3xl font-bold text-white leading-tight">{topic.title}</h1>
            </div>
          </div>
          <p className="text-white/90 text-sm leading-relaxed max-w-xl">{peopleSubtitle}</p>
          {!isPeople && (
            <div className="flex items-center gap-2 text-[11px] text-white/80 flex-wrap">
              <span className="px-3 py-1 rounded-full bg-black/25 border border-white/10">相关会议 {meetingCount}</span>
              <span className="px-3 py-1 rounded-full bg-black/25 border border-white/10">关键词 {topic.keywords.length}</span>
              <span className="px-3 py-1 rounded-full bg-black/25 border border-white/10">最近更新 {topic.lastUpdate}</span>
              {topic.keywords.slice(0, Math.max(1, topic.keywords.length)).map((k) => (
                <span key={k} className="px-3 py-1 rounded-full bg-black/20 border border-white/10 text-white/85">
                  #{k}
                </span>
              ))}
            </div>
          )}
        </div>
      </div>
      <div className="flex-1 overflow-y-auto px-3 -mt-3 pb-20 no-scrollbar z-10">
        {isPeople ? (
          <div className="space-y-3">
            <div className="flex items-center justify-between mb-2">
              <h3 className="text-white font-bold flex items-center"><FileText className="w-4 h-4 mr-2 text-blue-500" />成员贡献</h3>
              <span className="text-xs text-gray-500 bg-gray-900 px-2 py-1 rounded-lg border border-gray-800">{contributions.length} 位成员</span>
            </div>
            {contributions.map((c, idx) => (
              <div key={idx} className="bg-gray-900/80 border border-gray-800 p-4 rounded-2xl">
                <div className="flex items-center gap-3 mb-2">
                  <div className={`w-10 h-10 rounded-full ${c.color || 'bg-blue-500'} flex items-center justify-center text-sm font-bold text-white`}>{c.name[0]}</div>
                  <div>
                    <div className="text-white font-semibold text-sm">{c.name}</div>
                    <div className="text-[11px] text-gray-500">{c.role || '成员'} · 互动频率 {c.impact}</div>
                  </div>
                </div>
                <p className="text-gray-200 text-sm leading-relaxed">{c.highlight}</p>
              </div>
            ))}
          </div>
        ) : (
          <>
            <div className="bg-gray-900/70 border border-gray-800 rounded-2xl p-4 mt-6">
              <div className="flex items-center justify-between mb-2">
                <h3 className="text-white font-bold text-sm">决策 / 行动合集</h3>
                <span className="text-[11px] text-gray-500">{keyDecisions.length} 条</span>
              </div>
              <div className="space-y-2">
                {keyDecisions.map((d, idx) => (
                  <div key={idx} className="flex items-start gap-2 text-sm text-gray-200 bg-gray-800/50 rounded-lg p-2 border border-gray-700/60">
                    <span className="text-[10px] text-blue-300 mt-0.5">#</span>
                    <span>{d}</span>
                  </div>
                ))}
              </div>
            </div>
            <div className="flex items-center justify-between mb-4 mt-6">
              <h3 className="text-white font-bold flex items-center"><FileText className="w-4 h-4 mr-2 text-blue-500" />相关会议</h3>
              <span className="text-xs text-gray-500 bg-gray-900 px-2 py-1 rounded-lg border border-gray-800">{filteredMeetings.length} 个记录</span>
            </div>
            <div className="space-y-3">
              {filteredMeetings.length > 0 ? (
                filteredMeetings.map((rec) => (
                  <div
                    key={rec.id}
                    onClick={() => onMeetingClick && onMeetingClick(rec)}
                    className="bg-gray-900/80 border border-gray-800 p-4 rounded-2xl hover:bg-gray-800 hover:border-gray-700 transition-all cursor-pointer group"
                  >
                    <div className="flex justify-between items-start mb-2">
                      <div>
                        <div className="flex items-center gap-2 mb-1">
                          <TypeBadge type={rec.type} />
                          <span className="text-xs text-gray-500">{rec.date}</span>
                        </div>
                        <h4 className="text-white font-bold text-sm group-hover:text-blue-400 transition-colors">{rec.title}</h4>
                      </div>
                      <span className="text-[10px] font-mono text-gray-500 px-1.5 py-0.5 rounded border border-gray-800 bg-gray-900/60">{rec.duration}</span>
                    </div>
                    <div className="flex items-center justify-between mt-3">
                      <div className="flex -space-x-1.5">
                        {rec.mainSpeakers.slice(0, 3).map((s, i) => (
                          <div key={i} className={`w-5 h-5 rounded-full border border-gray-900 ${s.color} flex items-center justify-center text-[8px] text-white font-bold`}>
                            {s.name[0]}
                          </div>
                        ))}
                      </div>
                      {rec.hotspots > 0 && (
                        <div className="flex items-center text-[10px] text-red-400 font-medium">
                          <Zap className="w-3 h-3 mr-1" /> {rec.hotspots} 高能 {keyMeetings.includes(rec.id) && <span className="ml-1 px-1.5 py-0.5 rounded bg-yellow-500/20 text-yellow-300 border border-yellow-500/40">关键</span>}
                        </div>
                      )}
                    </div>
                  </div>
                ))
              ) : (
                <div className="flex flex-col items-center justify-center py-16 text-gray-500 border-2 border-dashed border-gray-800 rounded-2xl">
                  <FileText className="w-8 h-8 mb-2 opacity-50" />
                  <p className="text-xs">暂无相关会议记录</p>
                </div>
              )}
            </div>
          </>
        )}
      </div>
    </div>
  );
};

export default TopicDetailView;
