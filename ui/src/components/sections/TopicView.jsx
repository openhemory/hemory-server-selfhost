import React, { useMemo } from 'react';
import { Clock } from 'lucide-react';
import { Inspect } from '../atoms/ComponentInspector';
import { TOPICS_DATA } from '../../data/topics';
import { RECENT_RECORDINGS } from '../../data/recordings';

const TopicView = ({ setCurrentView, setSelectedTopic }) => {
  const topicsWithStats = useMemo(() => {
    return TOPICS_DATA.map((topic) => {
      const related = RECENT_RECORDINGS.filter(
        (r) => r.topicId === topic.id || (r.project && r.project === topic.title)
      );
      const count = related.length || topic.count || 0;
      const last = related[0]?.dateLabel || topic.lastUpdate;
      const lastDetail = related[0]?.date || topic.lastUpdate;
      return { ...topic, count, lastUpdate: last, lastDetail, relatedMeetings: related };
    });
  }, []);

  return (
    <div className="relative h-full w-full bg-gray-950 px-4 pt-6 overflow-y-auto no-scrollbar pb-24">
      <div className="mb-6"><h2 className="text-3xl font-bold text-white mb-1">Topics</h2><p className="text-gray-500 text-xs">对话主题聚类与洞察</p></div>
      <div className="space-y-6">
        {topicsWithStats.map((topic) => (
          <Inspect key={topic.id} name="TopicCard">
            <div
              onClick={() => { setSelectedTopic(topic); setCurrentView('topicDetail'); }}
              className={`bg-gradient-to-br ${topic.color} p-6 rounded-2xl cursor-pointer group hover:scale-[1.02] transition-all duration-300 shadow-2xl relative overflow-hidden flex flex-col`}
            >
            <div className="absolute top-0 right-0 w-40 h-40 bg-white/10 rounded-full blur-3xl -mr-10 -mt-10 pointer-events-none" />
            <div className="flex flex-col h-full relative z-10">
              <div className="flex items-center text-[10px] text-white/70 font-medium mb-3"><Clock className="w-3 h-3 mr-1.5" /> {topic.lastUpdate}</div>
              <h3 className="text-xl font-bold text-white mb-2 leading-tight pr-4">{topic.title}</h3>
              <p className="text-white/90 text-sm mb-6 leading-relaxed line-clamp-4">{topic.description}</p>
              <div className="mb-6">
                {topic.type === 'people' ? (
                  <div className="flex flex-col gap-2">
                    <div className="flex items-center">
                      <div className="flex -space-x-3 mr-3">
                        {topic.topSpeakers?.slice(0, 3).map((s, i) => (
                          <div key={i} className={`w-9 h-9 rounded-full border-2 border-white/20 ${s.color} flex items-center justify-center text-[10px] font-bold text-white shadow-lg`}>
                            {s.name[0]}
                          </div>
                        ))}
                      </div>
                      <span className="text-xs text-white/80">与你互动最多的 3 人</span>
                    </div>
                    <div className="text-[11px] text-white/70">最近一次互动：{topic.lastDetail || topic.lastUpdate}</div>
                  </div>
                ) : (
                  <>
                    <div className="flex items-baseline mb-3"><span className="text-5xl font-bold text-white tracking-tighter shadow-sm">{topic.count}</span><span className="text-sm text-white/80 ml-2 font-medium">个相关会议</span></div>
                    {topic.progress ? (
                      <div className="w-full">
                        <div className="w-full bg-black/20 rounded-full h-1.5 mb-2 backdrop-blur-sm"><div className="bg-white h-1.5 rounded-full shadow-[0_0_10px_rgba(255,255,255,0.5)]" style={{ width: `${topic.progress}%` }} /></div>
                        <div className="flex justify-between text-[10px] font-medium text-white/90"><span>进度 {topic.progress}%</span><span>{topic.deadline}</span></div>
                      </div>
                    ) : topic.topSpeakers ? (
                      <div className="flex items-center"><div className="flex -space-x-3 mr-3">{topic.topSpeakers.map((s, i) => (<div key={i} className={`w-9 h-9 rounded-full border-2 border-white/20 ${s.color} flex items-center justify-center text-[10px] font-bold text-white shadow-lg`}>{s.name[0]}</div>))}</div><span className="text-xs text-white/80">核心贡献者</span></div>
                    ) : null}
                  </>
                )}
              </div>
              <div className="mt-auto pt-4 w-full"><div className="flex gap-2 overflow-hidden flex-nowrap mask-linear w-full">{topic.keywords.map((k) => (<span key={k} className="px-3 py-1.5 rounded-xl bg-black/10 backdrop-blur-md text-[10px] font-bold text-white/90 border border-white/5 whitespace-nowrap">#{k}</span>))}</div></div>
            </div>
          </div>
          </Inspect>
        ))}
      </div>
    </div>
  );
};

export default TopicView;
