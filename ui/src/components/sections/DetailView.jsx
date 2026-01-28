import React, { useState, useRef, useEffect, useMemo } from 'react';
import { Sparkles, Award, FileText, ListTodo, ChevronLeft, Share, Trash2, ChevronRight } from 'lucide-react';
import { Inspect } from '../atoms/ComponentInspector';
import { MEETING_DETAIL_MOCK } from '../../data/meetingDetail';
import { TRANSCRIPT_DATA } from '../../data/transcript';

const DetailWaveform = ({ highlights, onMarkerClick }) => {
  const bars = Array.from({ length: 40 }, () => 20 + Math.random() * 50);
  return (
    <div className="relative h-24 w-full mb-6 pt-3">
      <div className="absolute bottom-[-18px] left-0 right-0 flex justify-between text-[10px] text-gray-600 font-mono px-4">
        <span>00:00</span><span>15:00</span><span>30:00</span><span>45:00</span>
      </div>
      <div className="h-full flex items-end justify-between px-4 gap-[2px]">
        {bars.map((height, i) => (
          <div key={i} className="flex-1 rounded-t-sm transition-all bg-gray-700" style={{ height: `${height}%` }} />
        ))}
      </div>
      {highlights?.map((h, idx) => {
        const position = Math.min(100, Math.max(0, (h.index / (bars.length - 1)) * 100));
        return (
          <div key={idx} className="absolute inset-0 pointer-events-none">
            <div
              className="absolute bottom-1 flex flex-col items-center pointer-events-auto cursor-pointer"
              style={{ left: `${position}%`, transform: 'translateX(-50%)' }}
              onClick={() => onMarkerClick && onMarkerClick(h.user)}
            >
              <div className="relative">
                <div className="absolute inset-0 rounded-full blur-sm opacity-60 bg-blue-400/40" />
                <div className={`relative w-8 h-8 rounded-full border-2 border-gray-900 flex items-center justify-center text-[10px] font-bold text-white shadow-lg ${h.user.color}`}>
                  {h.user.letter}
                </div>
              </div>
            </div>
          </div>
        );
      })}
    </div>
  );
};

const HighlightsSection = ({ highlights, onMarkerClick }) => {
  const filtered = useMemo(() => {
    const base = (highlights || []).filter((h) => {
      const name = h?.user?.name?.toLowerCase?.() || '';
      if (!name) return false;
      if (name.includes('others')) return false;
      return true;
    });
    return base.length ? base : highlights || [];
  }, [highlights]);

  const sorted = useMemo(() => {
    const clone = [...filtered];
    return clone.sort((a, b) => {
      const aMe = a.user?.name?.includes('Me') || a.user?.name?.includes('我');
      const bMe = b.user?.name?.includes('Me') || b.user?.name?.includes('我');
      if (aMe && !bMe) return -1;
      if (!aMe && bMe) return 1;
      return 0;
    });
  }, [filtered]);

  return (
    <div className="mb-6 bg-[#1a2035] border border-[#2d3748] rounded-2xl p-4 space-y-3">
      <div className="flex items-center justify-between">
        <div className="flex items-center text-sm font-bold text-white">
          <Sparkles className="w-4 h-4 mr-2 text-red-400" />
          高光时刻
        </div>
        <div className="text-[11px] text-gray-500">优先展示与你相关的观点</div>
      </div>
      <div className="mt-1 bg-gray-900/70 border border-gray-800 rounded-xl px-2 py-0.5">
        <DetailWaveform highlights={sorted} onMarkerClick={onMarkerClick} />
      </div>
      <div className="space-y-2">
        {sorted.map((h, i) => {
          const clean = (h.text || '提出了关键观点').replace(/^[：:\\s-]+/, '');
          const nameLower = h.user?.name?.toLowerCase?.() || '';
          const displayName = nameLower.includes('me') || h.user?.name === '我' ? 'Alex Chen (我)' : nameLower.includes('sarah') ? 'Sarah' : h.user?.name || '发言者';
          return (
            <div key={i} className="rounded-xl p-1">
              <div className="text-[12px] text-blue-300 font-semibold mb-1">{displayName}</div>
              <div className="text-gray-100 text-sm leading-relaxed italic relative pl-3">
                <span className="absolute left-0 top-0 text-blue-400 opacity-80">“</span>
                {clean}{clean.trim().endsWith('。') ? '' : '。'}
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
};

const ScoreCard = ({ score }) => (
  <div className="bg-gray-900 border border-gray-800 rounded-2xl p-5 flex items-center justify-between mb-6 relative overflow-hidden">
    <div className="flex items-center gap-4 relative z-10">
      <div className="relative w-16 h-16 flex items-center justify-center">
        <svg className="w-full h-full transform -rotate-90">
          <circle cx="32" cy="32" r="28" stroke="currentColor" strokeWidth="6" fill="transparent" className="text-gray-800" />
          <circle cx="32" cy="32" r="28" stroke="currentColor" strokeWidth="6" fill="transparent" strokeDasharray="175.9" strokeDashoffset={175.9 - (175.9 * score) / 100} className="text-green-500" />
        </svg>
        <span className="absolute text-xl font-bold text-white">{score}</span>
      </div>
      <div>
        <div className="flex items-center gap-2 mb-1"><h3 className="text-white font-bold text-lg">会议质量评分</h3><Award className="w-4 h-4 text-yellow-500" /></div>
        <div className="flex items-baseline"><span className="text-2xl font-bold text-blue-400 mr-1">{score}</span><span className="text-xs text-gray-500">/ 100</span></div>
      </div>
    </div>
    <ChevronRight className="w-5 h-5 text-gray-600" />
  </div>
);

const SummaryActionCard = ({ summary, decisions, todos, isOpen, onToggle, titleOverride, fullText }) => {
  const sortedTodos = (todos || []).sort((a, b) => {
    const ownerA = (a.owner || '').toLowerCase();
    const ownerB = (b.owner || '').toLowerCase();
    const isMeA = ownerA.includes('me') || ownerA.includes('我') || ownerA.includes('alex');
    const isMeB = ownerB.includes('me') || ownerB.includes('我') || ownerB.includes('alex');
    if (isMeA && !isMeB) return -1;
    if (!isMeA && isMeB) return 1;
    return 0;
  });
  const showFullText = isOpen && fullText && fullText.trim() && fullText.trim() !== (summary || '').trim();

  return (
    <div className="bg-[#1a2035] border border-[#2d3748] rounded-2xl p-5 mb-6 relative overflow-hidden hover:border-blue-500/30 transition-all space-y-4">
      <div className="flex items-center justify-between">
        <div className="flex items-center gap-2">
          <FileText className="w-4 h-4 text-blue-400" />
          <h3 className="text-white font-bold text-sm">{titleOverride || '核心决策与代办'}</h3>
        </div>
        <button onClick={onToggle} className="text-[11px] text-blue-300 font-semibold px-3 py-1 rounded-full bg-blue-500/10 border border-blue-500/30 hover:bg-blue-500/20 transition-colors">
          {isOpen ? '收起' : '查看全部'}
        </button>
      </div>

      <div className="space-y-4">
        <div className="space-y-2">
          <div className="flex items-center gap-3">
            <span className="text-sm font-semibold text-white">内容纪要</span>
            <span className="inline-flex items-center px-2 py-1 text-[11px] rounded-full bg-blue-500/10 text-blue-200 border border-blue-500/20">内容纪要</span>
          </div>
          {showFullText ? (
            <div className="text-sm text-gray-200 leading-relaxed whitespace-pre-wrap">
              {fullText}
            </div>
          ) : (
            <p className="text-gray-200 text-sm leading-relaxed">{summary}</p>
          )}
        </div>

        {decisions && decisions.length > 0 && (
          <div className="space-y-2">
            <div className="flex items-center gap-3">
              <span className="text-sm font-semibold text-white">决策</span>
              <span className="inline-flex items-center px-2 py-1 text-[11px] rounded-full bg-blue-500/10 text-blue-200 border border-blue-500/20">决策</span>
            </div>
            <div className="space-y-2">
              {decisions.map((d, i) => (
                <div key={i} className="flex items-start text-sm text-gray-100 leading-relaxed">
                  <span className="w-2 h-2 bg-blue-400 rounded-full mt-1.5 mr-2 shrink-0" />
                  <span>{typeof d === 'string' ? d : d.text}</span>
                </div>
              ))}
            </div>
          </div>
        )}

        {sortedTodos.length > 0 && (
          <div className="space-y-2">
            <div className="flex items-center gap-3">
              <span className="text-sm font-semibold text-white">待办</span>
              <span className="inline-flex items-center px-2 py-1 text-[11px] rounded-full bg-purple-500/10 text-purple-200 border border-purple-500/20">待办</span>
            </div>
            <div className="space-y-2">
              {sortedTodos.map((todo, i) => {
                const owner = todo.owner || 'AI';
                const isMe = owner.toLowerCase().includes('me') || owner === '我' || owner.toLowerCase().includes('alex');
                return (
                  <div key={i} className="flex items-start gap-2 text-sm text-gray-100 leading-relaxed">
                    <span className="w-2 h-2 bg-purple-400 rounded-full mt-2 shrink-0" />
                    <div className="space-y-1">
                      <p>{typeof todo === 'string' ? todo : todo.text}</p>
                      <div className="text-xs text-gray-500">@{owner}{isMe ? ' · 我负责' : ''}</div>
                    </div>
                  </div>
                );
              })}
            </div>
          </div>
        )}
      </div>
    </div>
  );
};

const buildChatMessages = (meeting, isChat) => {
  if (!isChat) return TRANSCRIPT_DATA;
  const participants = meeting?.mainSpeakers?.length ? meeting.mainSpeakers.map((s) => s.name) : ['Alex', 'Me', 'Sarah', 'Mike'];
  const baseSpeaker = participants[0] || 'Alex';
  const other = participants[1] || 'Me';
  const extra = participants.slice(2);
  const script = [
    { speaker: baseSpeaker, text: '刚才 AI 话题有点意思，大家怎么看未来的工作形态？' },
    { speaker: other, text: '我觉得会有更多协作机会，至少现在效率提升不少。' },
    { speaker: extra[0] || 'Sarah', text: '我关心的是体验，不要让人有被监视的感觉。' },
    { speaker: baseSpeaker, text: '是的，隐私和体验平衡很重要，下周要不要线下聊聊？' },
    { speaker: other, text: '可以，正好一起吃个火锅。' }
  ];
  return script.map((m, idx) => ({
    id: `chat-${idx}`,
    speaker: m.speaker,
    time: `00:${(idx + 1) * 5}`.padStart(5, '0'),
    text: m.text,
    isMe: m.speaker.includes('Me')
  }));
};

const DetailView = ({ onBack, activeSummaryTab, setActiveSummaryTab, summaryData, isGeneratingSummary, handleGenerateSummary, meeting, onShare, onDelete }) => {
  const [activeSpeakerChat, setActiveSpeakerChat] = useState(null);
  const [showChatModal, setShowChatModal] = useState(false);
  const [isSummaryOpen, setIsSummaryOpen] = useState(false);
  const [showQualityDetail, setShowQualityDetail] = useState(false);
  const [showScrollTop, setShowScrollTop] = useState(false);
  const chatContainerRef = useRef(null);
  const messageRefs = useRef({});
  const highlights = useMemo(() => {
    const speakers = meeting?.mainSpeakers?.length ? meeting.mainSpeakers : MEETING_DETAIL_MOCK.highlights.map((h) => h.user);
    const alexSpeaker = speakers.find((s) => s.name?.toLowerCase?.().includes('alex'));
    const userSelf = { name: 'Alex Chen', color: alexSpeaker?.color || 'bg-blue-500', letter: 'A' };
    const buildUser = (s) => ({ name: s.name, letter: (s.name || 'U')[0], color: s.color || 'bg-blue-500' });
    const findByName = (nameText) => {
      if (!nameText) return null;
      const lower = nameText.toLowerCase();
      if (lower === 'me' || lower === '我' || lower.includes('alex')) return userSelf;
      return speakers.find((s) => s.name?.toLowerCase() === lower) || speakers.find((s) => lower.includes(s.name?.toLowerCase?.() || ''));
    };
    const prioritize = (list) => {
      const isMe = (n) => n.user?.name === 'Alex Chen' || n.user?.name?.toLowerCase?.().includes('me');
      const isSarah = (n) => n.user?.name?.toLowerCase?.().includes('sarah');
      const meItem = list.find(isMe);
      const sarahItem = list.find(isSarah);
      const others = list.filter((n) => n !== meItem && n !== sarahItem);
      return [meItem, sarahItem, ...others].filter(Boolean);
    };

    if (meeting?.hotspotContent?.points?.length) {
      const mapped = meeting.hotspotContent.points.map((p, idx) => {
        const match = p.text?.split(':')[0]?.trim() || '';
        const speaker = findByName(match) || { name: match || 'Guest', color: 'bg-blue-500' };
        const cleanText = p.text?.includes(':') ? p.text.split(':').slice(1).join(':').trim() : p.text;
        return {
          user: buildUser(speaker),
          text: cleanText || `${speaker.name} 的高光发言`,
          index: (idx + 1) * 10
        };
      });
      // 补充未出现在高光点中的主讲人，保证卡片与详情一致
      const mappedNames = mapped.map((m) => m.user.name);
      const missing = speakers.filter((s) => !mappedNames.includes(s.name));
      const extras = missing.map((s, i) => ({
        user: buildUser(s),
        text: `${s.name} 补充了核心意见，待后续跟进。`,
        index: (mapped.length + i + 1) * 10
      }));
      const merged = prioritize([...mapped, ...extras]);
      // 重新分布 index，使所有人都能在波形上可见
      return merged.map((item, i) => ({
        ...item,
        index: Math.round(((i + 1) / (merged.length + 1)) * 36)
      }));
    }

    if (speakers.length) {
      return prioritize(
        speakers.slice(0, 3).map((s, idx) => ({
          user: buildUser(s),
          text: meeting?.category === '闲聊' ? `${s.name} 分享了有趣话题` : `${s.name} 的高光发言`,
          index: (idx + 1) * 10
        }))
      );
    }

    return prioritize(MEETING_DETAIL_MOCK.highlights);
  }, [meeting]);
  const isChatMeeting = meeting?.category === '闲聊';
  const isInspiration = meeting?.category === '灵感' || meeting?.type === 'Idea';
  const chatMessages = useMemo(() => {
    return buildChatMessages(meeting, isChatMeeting);
  }, [isChatMeeting, meeting]);

  const scrollToSpeaker = (speaker) => {
    if (!chatContainerRef.current || !speaker) return;
    const target = chatMessages.find((m) => m.speaker.includes(speaker.name.split(' ')[0] || speaker.name));
    if (target && messageRefs.current[target.id]) {
      messageRefs.current[target.id].scrollIntoView({ behavior: 'smooth', block: 'center' });
    }
  };

  useEffect(() => {
    const container = chatContainerRef.current;
    if (!container) return;
    const onScroll = () => setShowScrollTop(container.scrollTop > 120);
    container.addEventListener('scroll', onScroll);
    return () => container.removeEventListener('scroll', onScroll);
  }, [showChatModal, chatMessages]);

  const fallbackMeeting = meeting || {
    title: '会话详情',
    date: '今天',
    duration: '45:00',
    type: '会议',
    speakers: 4,
    qualityScore: MEETING_DETAIL_MOCK.quality.score,
    hotspotContent: { points: MEETING_DETAIL_MOCK.highlights.map((h) => ({ type: 'support', text: h.text })) }
  };
  const summaryTitle = isChatMeeting ? '聊天话题总结' : isInspiration ? '个人灵感总结' : '智能会议纪要';
  const chatFullText = `聊天场景总结（模拟）：
- 话题流：日常闲聊延伸到 AI 与职业规划，情绪轻松友好。
- 情绪基调：整体正向，夹杂少量思考与自嘲，气氛活跃。
- 关键摘录：
  · “AI 会不会抢我工作？”——引出对未来的不确定讨论。
  · “下周一起吃火锅吧”——社交邀约，关系维系。
- 后续建议：保持双周一次线下聚会，沉淀‘兴趣清单’供下次闲聊。`;

  return (
    <div className="relative h-full w-full bg-gray-950 flex flex-col">
      <div className="px-3 py-4 flex items-center justify-between bg-gray-950 z-10 sticky top-0">
        <Inspect name="BackButton" inline>
          <button onClick={onBack} className="p-2 -ml-2 rounded-full hover:bg-gray-800 text-white transition-colors">
            <ChevronLeft className="w-6 h-6" />
          </button>
        </Inspect>
        <h2 className="text-white font-bold text-base tracking-wide">{meeting?.title || '会话详情'}</h2>
        <div className="flex gap-2">
          <Inspect name="ShareButton" inline>
            <button className="p-2 rounded-full hover:bg-gray-800 text-white transition-colors" onClick={() => onShare && onShare(fallbackMeeting)}>
              <Share className="w-5 h-5" />
            </button>
          </Inspect>
          <Inspect name="DeleteButton" inline>
            <button className="p-2 -mr-2 rounded-full hover:bg-gray-800 text-red-400 transition-colors" onClick={() => onDelete && onDelete()}>
              <Trash2 className="w-5 h-5" />
            </button>
          </Inspect>
        </div>
      </div>

      <div className="flex-1 overflow-y-auto no-scrollbar px-3 pt-2">
        <div className="mt-1 animate-in fade-in slide-in-from-bottom duration-500 space-y-4">
          <Inspect name="SummaryActionCard">
            <SummaryActionCard
              summary={summaryData?.overview || MEETING_DETAIL_MOCK.memo}
            decisions={MEETING_DETAIL_MOCK.keyDecisions}
            isOpen={isSummaryOpen}
            onToggle={() => setIsSummaryOpen((v) => !v)}
            todos={MEETING_DETAIL_MOCK.todos}
            fullText={
              isChatMeeting
                ? chatFullText
                : `${summaryData?.overview || MEETING_DETAIL_MOCK.memo}\n\nAI 全文纪要（模拟）：\n- 议题概览：团队确认 V2.0 导入流程以“无感”体验为目标，采用顶部微状态提示。\n- 关键讨论：${MEETING_DETAIL_MOCK.highlights[0]?.text || ''}\n- 决策要点：${MEETING_DETAIL_MOCK.keyDecisions.join('；')}`
            }
            titleOverride={summaryTitle}
            />
          </Inspect>

          {!isInspiration && (
            <Inspect name="HighlightsSection">
              <HighlightsSection
              highlights={highlights}
              onMarkerClick={(user) => {
                setActiveSpeakerChat(user);
                setShowChatModal(true);
                setTimeout(() => scrollToSpeaker(user), 50);
              }}
              />
            </Inspect>
          )}

          {!isChatMeeting && !isInspiration && (
            <>
              <Inspect name="ScoreCard">
                <div onClick={() => setShowQualityDetail(true)}>
                  <ScoreCard score={MEETING_DETAIL_MOCK.quality.score} />
                </div>
              </Inspect>
            </>
          )}
        </div>
      </div>

      {showChatModal && activeSpeakerChat && (
        <div className="absolute inset-0 bg-black/40 z-40" onClick={() => { setShowChatModal(false); setActiveSpeakerChat(null); }}>
          <div className="absolute bottom-0 left-0 right-0 bg-gray-900 rounded-t-3xl border border-gray-800 shadow-2xl p-4 max-h-[78vh] overflow-hidden" onClick={(e) => e.stopPropagation()}>
            <div className="w-full flex justify-center pb-2"><div className="w-12 h-1.5 bg-gray-700 rounded-full"></div></div>
            <div className="flex items-center gap-3 mb-3">
              <div className={`w-10 h-10 rounded-full flex items-center justify-center text-sm font-bold text-white ${activeSpeakerChat.color}`}>{activeSpeakerChat.letter}</div>
              <div>
                <div className="text-white font-bold">{activeSpeakerChat.name}</div>
                <div className="text-xs text-gray-500">高光发言回放</div>
              </div>
            </div>
            <div ref={chatContainerRef} className="space-y-3 overflow-y-auto max-h-[62vh] pr-2">
              {chatMessages.length === 0 && <div className="text-gray-500 text-sm">暂无该说话人的对话记录。</div>}
              {chatMessages.map((msg) => (
                <div key={msg.id} ref={(el) => (messageRefs.current[msg.id] = el)} className={`flex ${msg.speaker.includes('Me') ? 'justify-end' : 'justify-start'}`}>
                  <div className={`max-w-[85%] p-3 rounded-2xl text-sm ${msg.speaker.includes('Me') ? 'bg-blue-600 text-white rounded-br-none' : 'bg-gray-800 text-gray-200 rounded-bl-none'}`}>
                    <div className="text-[11px] text-gray-400 mb-1">{msg.speaker} · {msg.time}</div>
                    <div>{msg.text}</div>
                  </div>
                </div>
              ))}
            </div>
            {showScrollTop && (
              <button onClick={() => chatContainerRef.current?.scrollTo({ top: 0, behavior: 'smooth' })} className="mt-3 ml-auto px-3 py-1 rounded-full bg-gray-800 text-xs text-gray-200 border border-gray-700">回到顶部</button>
            )}
          </div>
        </div>
      )}

      {showQualityDetail && (
        <div className="absolute inset-0 bg-black/70 backdrop-blur-sm z-40 flex items-center justify-center px-4" onClick={() => setShowQualityDetail(false)}>
          <div className="w-full max-w-sm bg-gray-900 border border-gray-800 rounded-2xl p-5 shadow-2xl space-y-4" onClick={(e) => e.stopPropagation()}>
            <div className="flex items-center justify-between">
              <div className="text-white font-bold text-lg">会议评分细节</div>
              <button onClick={() => setShowQualityDetail(false)} className="text-gray-400 hover:text-white text-sm">关闭</button>
            </div>
            <div className="space-y-3 text-sm text-gray-200">
              <div className="bg-gray-800/60 border border-gray-700 rounded-xl p-3">
                <div className="flex items-center justify-between mb-1"><span className="font-semibold">体验流畅度</span><span className="text-blue-400 font-bold">27/30</span></div>
                <p className="text-gray-400 text-xs leading-relaxed">UI 反馈及时，语音转写延迟低，参会者反馈界面清晰。</p>
              </div>
              <div className="bg-gray-800/60 border border-gray-700 rounded-xl p-3">
                <div className="flex items-center justify-between mb-1"><span className="font-semibold">协作参与度</span><span className="text-emerald-400 font-bold">33/35</span></div>
                <p className="text-gray-400 text-xs leading-relaxed">主要发言人分布均衡，讨论活跃，未出现长时间沉默。</p>
              </div>
              <div className="bg-gray-800/60 border border-gray-700 rounded-xl p-3">
                <div className="flex items-center justify-between mb-1"><span className="font-semibold">信息密度与结论</span><span className="text-amber-400 font-bold">28/35</span></div>
                <p className="text-gray-400 text-xs leading-relaxed">关键信息提炼充分，但仍有两项决策需跟进确认。</p>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};

export default DetailView;
