import React, { useMemo, useState, useEffect, useRef } from 'react';
import { ChevronLeft, CalendarDays, Calendar as CalendarIcon, AlarmClock, CalendarCheck, Zap, Lightbulb, X, User, CheckCircle2, Quote, UserPlus, Plus, MessageSquare, Share as ShareIcon, QrCode } from 'lucide-react';
import MeetingCard from './MeetingCard';
import { RECENT_RECORDINGS } from '../../data/recordings';
import { getSpeakerInsight } from '../../data/speakerInsights';
import { FullCalendarModal, ReminderModal, SyncConfirmationModal } from './modals';

const CalendarView = ({ setCurrentView, onShare, onTopicClick, onMeetingClick }) => {
  const [viewCenterDate, setViewCenterDate] = useState(new Date());
  const [selectedDate, setSelectedDate] = useState(new Date());
  const [activeHotspot, setActiveHotspot] = useState(null);
  const [activeSpeakerInsight, setActiveSpeakerInsight] = useState(null);
  const [speakerShare, setSpeakerShare] = useState(null);
  const [isCalendarModalOpen, setIsCalendarModalOpen] = useState(false);
  const [isReminderModalOpen, setIsReminderModalOpen] = useState(false);
  const [isSyncModalOpen, setIsSyncModalOpen] = useState(false);
  const [hasSyncedCalendar, setHasSyncedCalendar] = useState(false);
  const [futureMeetings, setFutureMeetings] = useState([]);
  const [editingMeeting, setEditingMeeting] = useState(null);

  const scrollRef = useRef(null);
  const ITEM_WIDTH = 72;

  const handleSaveMeeting = (meetingDetails) => {
    if (meetingDetails.id) {
      setFutureMeetings((prev) =>
        prev.map((m) =>
          m.id === meetingDetails.id
            ? { ...m, title: meetingDetails.title, time: meetingDetails.time, repeatDays: meetingDetails.repeatDays || [], autoRecord: meetingDetails.autoRecord || false }
            : m
        )
      );
    } else {
      const newMeeting = {
        id: Date.now(),
        title: meetingDetails.title,
        dateLabel: "未来",
        date: selectedDate.toDateString(),
        time: meetingDetails.time || "10:00 - 11:00",
        duration: "1h",
        type: 'Scheduled',
        category: "日程",
        mainSpeakers: [],
        hotspots: 0,
        energy: [],
        repeatDays: meetingDetails.repeatDays || [],
        autoRecord: meetingDetails.autoRecord || false
      };
      setFutureMeetings((prev) => [...prev, newMeeting]);
    }
    setEditingMeeting(null);
  };

  const handleRemoveMeeting = (id) => { setFutureMeetings((prev) => prev.filter((m) => m.id !== id)); };
  const handleEditMeeting = (meeting) => { setEditingMeeting(meeting); setIsReminderModalOpen(true); };
  const simulateCalendarEvents = () => {
    const now = new Date();
    const templates = [
      { title: "系统日历 · 团队周会", offset: 1, time: "09:30 - 10:30" },
      { title: "系统日历 · 设计评审", offset: 2, time: "15:00 - 16:00" },
      { title: "系统日历 · 客户对齐", offset: 3, time: "11:00 - 12:00" }
    ];
    return templates.map((tpl) => {
      const d = new Date(now);
      d.setDate(d.getDate() + tpl.offset);
      return {
        id: `cal-${tpl.offset}`,
        title: tpl.title,
        dateLabel: "未来",
        date: d.toDateString(),
        time: tpl.time,
        duration: tpl.time.split('-')[1]?.trim() || "1h",
        type: 'Scheduled',
        category: "日程",
        mainSpeakers: [],
        hotspots: 0,
        energy: [],
        repeatDays: [],
        autoRecord: false,
      };
    });
  };

  const handleSyncConfirm = () => {
    const synced = simulateCalendarEvents();
    setFutureMeetings((prev) => {
      const existingIds = new Set(prev.map((m) => m.id));
      const merged = [...prev];
      synced.forEach((item) => { if (!existingIds.has(item.id)) merged.push(item); });
      return merged;
    });
    setHasSyncedCalendar(true);
    setIsSyncModalOpen(false);
  };

  const bookedDates = useMemo(() => {
    const set = new Set();
    futureMeetings.forEach((m) => {
      if (m.date) set.add(new Date(m.date).toDateString());
    });
    return set;
  }, [futureMeetings]);

  const days = useMemo(() => {
    const dates = [];
    const centerTime = viewCenterDate.getTime();
    const todayStr = new Date().toDateString();
    const todayStart = new Date(); todayStart.setHours(0, 0, 0, 0);
    const yesterday = new Date(); yesterday.setDate(yesterday.getDate() - 1);
    const yesterdayStr = yesterday.toDateString();
    for (let i = -14; i <= 14; i++) {
      const d = new Date(centerTime); d.setDate(d.getDate() + i);
      const dStr = d.toDateString();
      const dayName = d.toLocaleDateString('zh-CN', { weekday: 'short' });
      const dayNum = d.getDate();
      const isToday = dStr === todayStr;
      const isYesterday = dStr === yesterdayStr;
      let label = isToday ? "今天" : "";
      let count = 0;
      if (isToday) count += RECENT_RECORDINGS.filter((r) => r.dateLabel === '今天').length;
      else if (isYesterday) count += RECENT_RECORDINGS.filter((r) => r.dateLabel === '昨天').length;
      else if (d < new Date()) count = Math.random() > 0.7 ? 1 : 0;
      count += futureMeetings
        .filter((m) => {
          const md = new Date(m.date); md.setHours(0, 0, 0, 0);
          return md >= todayStart;
        })
        .filter((m) => m.date === dStr).length;
      dates.push({ day: dayName, date: dayNum, fullDate: d, label: label, isFuture: d > new Date(), count: count });
    }
    return dates;
  }, [viewCenterDate, futureMeetings]);

  useEffect(() => { if (scrollRef.current) scrollRef.current.scrollTo({ left: 14 * ITEM_WIDTH, behavior: 'instant' }); }, [viewCenterDate]);

  const handleDateClick = (date, index) => { setSelectedDate(date); if (scrollRef.current) scrollRef.current.scrollTo({ left: index * ITEM_WIDTH, behavior: 'smooth' }); };
  const handleFullCalendarSelect = (date) => { setViewCenterDate(date); setSelectedDate(date); setIsCalendarModalOpen(false); };
  const handleScroll = () => {
    if (scrollRef.current) {
      const scrollLeft = scrollRef.current.scrollLeft;
      const index = Math.round(scrollLeft / ITEM_WIDTH);
      if (index >= 0 && index < days.length) {
        const centeredDay = days[index];
        if (selectedDate && centeredDay.fullDate.toDateString() !== selectedDate.toDateString()) {
          setSelectedDate(centeredDay.fullDate);
        }
      }
    }
  };

  const displayMeetings = useMemo(() => {
    const selectedDateStr = selectedDate.toDateString();
    const isToday = selectedDateStr === new Date().toDateString();
    const yesterday = new Date(); yesterday.setDate(yesterday.getDate() - 1);
    const isYesterday = selectedDateStr === yesterday.toDateString();
    let past = [];
    if (isToday) past = RECENT_RECORDINGS.filter((r) => r.dateLabel === "今天");
    else if (isYesterday) past = RECENT_RECORDINGS.filter((r) => r.dateLabel === "昨天");
    const todayStart = new Date(); todayStart.setHours(0, 0, 0, 0);
    const future = futureMeetings.filter((m) => {
      const md = new Date(m.date); md.setHours(0, 0, 0, 0);
      return md >= todayStart && m.date === selectedDateStr;
    });
    return [...past, ...future];
  }, [selectedDate, futureMeetings]);

  const isFutureOrToday = useMemo(() => {
    const todayStart = new Date(); todayStart.setHours(0, 0, 0, 0);
    const sel = new Date(selectedDate); sel.setHours(0, 0, 0, 0);
    return sel >= todayStart;
  }, [selectedDate]);

  const selectedDayObj = days.find((d) => d.fullDate.toDateString() === selectedDate.toDateString()) || {};
  const groupedMeetings = displayMeetings.reduce((acc, meeting) => { const cat = meeting.category || '其他'; if (!acc[cat]) acc[cat] = []; acc[cat].push(meeting); return acc; }, {});
  const handleHotspotClick = (content) => { setActiveHotspot(content); };
  const handleSpeakerClick = (speaker) => { const insight = getSpeakerInsight(speaker.name); setActiveSpeakerInsight({ ...speaker, ...insight }); };

  return (
    <div className="flex flex-col h-full bg-gray-950 relative">
      <div className="px-3 pt-6 pb-2 flex items-center justify-between bg-gray-950 z-20">
        <button onClick={() => setCurrentView('home')} className="p-2 -ml-2 rounded-full hover:bg-white/10 text-white transition-colors"><ChevronLeft className="w-6 h-6" /></button>
        <div className="flex flex-col items-center"><h2 className="text-white font-medium text-lg tracking-wide">日程</h2></div>
        <button onClick={() => setIsCalendarModalOpen(true)} className="p-2 -mr-2 rounded-full hover:bg-white/10 text-white transition-colors"><CalendarDays className="w-5 h-5" /></button>
      </div>
      <div className="pt-4 pb-4 border-b border-gray-800/50 bg-gray-900/30">
        <div ref={scrollRef} onScroll={handleScroll} className="flex overflow-x-auto no-scrollbar snap-x snap-mandatory px-[calc(50%-36px)] space-x-4">
          {days.map((d, i) => {
            const isSelected = d.fullDate.toDateString() === selectedDate.toDateString();
            let barHeight = 4;
            if (d.count > 0) barHeight = Math.min(24 + d.count * 14, 80);
            return (
              <div key={i} onClick={() => handleDateClick(d.fullDate, i)} className="flex-shrink-0 snap-center w-14 flex flex-col items-center group transition-all duration-300 cursor-pointer">
                <span className={`text-[10px] font-bold mb-1 transition-colors ${isSelected ? 'text-blue-400' : 'text-gray-500'}`}>{d.label || d.day}</span>
                <span className={`text-sm font-bold mb-3 transition-colors ${isSelected ? 'text-white scale-110' : 'text-gray-400'}`}>{d.date}</span>
                <div className="h-24 w-8 flex items-end justify-center relative">
                  {d.isFuture ? (
                    d.count === 0 ? (
                      <div className={`w-full rounded-md border-2 border-dashed border-gray-800 bg-transparent flex items-center justify-center ${isSelected ? 'border-gray-600' : ''}`} style={{ height: '40px' }} />
                    ) : (
                      <div className={`w-full rounded-md transition-all duration-500 border border-white/5 flex items-start justify-center pt-1 ${isSelected ? 'bg-blue-900/50 text-blue-200 border-blue-500/30' : 'bg-gray-800 text-gray-500'}`} style={{ height: `${barHeight}px` }}><span className="text-[10px] font-bold">{d.count}</span></div>
                    )
                  ) : (
                    <div className={`w-full rounded-md transition-all duration-500 border border-white/5 flex items-start justify-center pt-1 ${isSelected ? 'bg-gradient-to-t from-blue-600 to-blue-400 text-white shadow-[0_0_15px_rgba(59,130,246,0.4)]' : d.count === 0 ? 'bg-gray-800/50' : 'bg-gray-800 text-gray-500'}`} style={{ height: `${barHeight}px` }}>{d.count > 0 && <span className="text-[10px] font-bold">{d.count}</span>}</div>
                  )}
                  {isSelected && <div className="absolute -bottom-4 w-1 h-1 bg-blue-500 rounded-full animate-pulse" />}
                </div>
              </div>
            );
          })}
        </div>
      </div>
      <div className="flex-1 overflow-y-auto px-3 py-6 no-scrollbar space-y-8">
        {displayMeetings.length > 0 ? (
          <>
            {Object.keys(groupedMeetings).map((category) => (
              <div key={category} className="animate-in fade-in slide-in-from-bottom duration-500">
                <h3 className="text-xl font-bold text-white mb-4 flex items-center">{category}<span className="ml-2 text-xs font-normal text-gray-500 bg-gray-800 px-2 py-0.5 rounded-full">{groupedMeetings[category].length}</span></h3>
                <div className="space-y-4">
                  {groupedMeetings[category].map((rec) => (<MeetingCard key={rec.id} rec={rec} onClick={() => onMeetingClick(rec)} onTopicClick={onTopicClick} onHotspotClick={(content) => handleHotspotClick(content || rec.hotspotContent)} onSpeakerClick={handleSpeakerClick} onDelete={rec.type === 'Scheduled' ? handleRemoveMeeting : undefined} onShare={onShare} onEdit={rec.type === 'Scheduled' ? handleEditMeeting : undefined} />))}
              </div>
            </div>
          ))}
            {isFutureOrToday && (
              <div className="pt-4 pb-8 animate-in fade-in slide-in-from-bottom duration-500 space-y-3">
                <button onClick={() => { setEditingMeeting(null); setIsReminderModalOpen(true); }} className="w-full py-3 border-2 border-dashed border-gray-700 rounded-2xl flex items-center justify-center text-gray-500 hover:text-white hover:border-gray-500 hover:bg-gray-800/50 transition-all group"><Plus className="w-5 h-5 mr-2 group-hover:scale-110 transition-transform" /> 添加新提醒</button>
                {!hasSyncedCalendar && (
                  <button onClick={() => setIsSyncModalOpen(true)} className="w-full py-3 bg-gray-800 hover:bg-gray-700 text-white rounded-xl border border-gray-700 flex items-center justify-center transition-colors group">
                    <CalendarCheck className="w-4 h-4 mr-2 text-green-400 group-hover:text-green-300" /> 同步日历日程
                  </button>
                )}
              </div>
            )}
          </>
        ) : (
          selectedDayObj.isFuture ? (
            <div className="flex flex-col items-center justify-center py-12 animate-in fade-in zoom-in duration-500">
              <div className="w-16 h-16 bg-gray-800/30 rounded-full flex items-center justify-center mb-4 border border-gray-700/50 border-dashed"><CalendarDays className="w-6 h-6 text-gray-500" /></div>
              <p className="text-sm font-medium text-gray-400 mb-6">{selectedDayObj.fullDate && selectedDayObj.fullDate.toLocaleDateString('zh-CN', { month: 'long', day: 'numeric' })}暂无安排</p>
              <div className="flex flex-col gap-3 w-full max-w-xs">
                <button onClick={() => { setEditingMeeting(null); setIsReminderModalOpen(true); }} className="w-full py-3 bg-gray-800 hover:bg-gray-700 text-white rounded-xl border border-gray-700 flex items-center justify-center transition-colors group">
                  <AlarmClock className="w-4 h-4 mr-2 text-blue-400 group-hover:text-blue-300" /> 预约自动录音
                </button>
                {!hasSyncedCalendar && (
                  <button onClick={() => setIsSyncModalOpen(true)} className="w-full py-3 bg-gray-800 hover:bg-gray-700 text-white rounded-xl border border-gray-700 flex items-center justify-center transition-colors group">
                    <CalendarCheck className="w-4 h-4 mr-2 text-green-400 group-hover:text-green-300" /> 同步日历日程
                  </button>
                )}
              </div>
            </div>
          ) : (
            <div className="flex flex-col items-center justify-center py-20 text-gray-500 animate-in fade-in zoom-in duration-500"><div className="w-16 h-16 bg-gray-800/30 rounded-full flex items-center justify-center mb-4 border border-gray-700/50"><CalendarIcon className="w-6 h-6 text-gray-600" /></div><p className="text-sm font-medium text-gray-400">该日期无记录</p></div>
          )
        )}
      </div>
      <FullCalendarModal
        isOpen={isCalendarModalOpen}
        onClose={() => setIsCalendarModalOpen(false)}
        selectedDate={selectedDate}
        onSelectDate={handleFullCalendarSelect}
        centerDate={viewCenterDate}
        onChangeMonth={setViewCenterDate}
        bookedDates={bookedDates}
      />
      <ReminderModal isOpen={isReminderModalOpen} onClose={() => setIsReminderModalOpen(false)} date={selectedDate} onSave={handleSaveMeeting} meetingToEdit={editingMeeting} />
      <SyncConfirmationModal isOpen={isSyncModalOpen} onClose={() => setIsSyncModalOpen(false)} onConfirm={handleSyncConfirm} />
      {activeHotspot && (
        <>
          <div className="absolute inset-0 bg-black/40 z-30" onClick={() => setActiveHotspot(null)} />
          <div className="absolute bottom-0 left-0 right-0 z-40 bg-gray-900 border-t border-gray-700 rounded-t-3xl shadow-2xl animate-in slide-in-from-bottom duration-300 flex flex-col max-h-[70vh]">
            <div className="w-full flex justify-center pt-3 pb-1" onClick={() => setActiveHotspot(null)}><div className="w-12 h-1.5 bg-gray-700 rounded-full" /></div>
            <div className="px-6 py-4 flex justify-between items-start border-b border-gray-800"><div><div className="flex items-center text-red-400 text-xs font-bold uppercase tracking-wider mb-1"><Zap className="w-3 h-3 mr-1 fill-red-400" />高能时刻 AI 洞察</div><h3 className="text-xl font-bold text-white">{activeHotspot.topic || "核心争议点分析"}</h3></div><button onClick={() => setActiveHotspot(null)} className="p-1 rounded-full bg-gray-800 text-gray-400 hover:text-white"><X className="w-5 h-5" /></button></div>
            <div className="p-6 overflow-y-auto">{activeHotspot.summary ? <><div className="bg-gray-800/50 p-4 rounded-xl mb-6"><p className="text-gray-300 text-sm leading-relaxed">{activeHotspot.summary}</p></div><h4 className="text-white font-medium mb-3 flex items-center"><Lightbulb className="w-4 h-4 mr-2 text-yellow-500" />重要结论与观点</h4><div className="space-y-3">{activeHotspot.points?.map((point, idx) => (<div key={idx} className="flex items-start"><div className={`w-1.5 h-1.5 rounded-full mt-1.5 mr-3 flex-shrink-0 ${point.type === 'conclusion' ? 'bg-green-500' : point.type === 'concern' ? 'bg-red-400' : 'bg-blue-400'}`} /><p className={`text-sm ${point.type === 'conclusion' ? 'text-green-200 font-medium' : 'text-gray-300'}`}>{point.text}</p></div>))}</div></> : <div className="text-center py-8 text-gray-500"><p>该时刻暂无详细分析。</p></div>}</div>
            <div className="p-4 border-t border-gray-800 bg-gray-900 pb-8"><button className="w-full py-3 bg-blue-600 hover:bg-blue-500 text-white rounded-xl font-medium text-sm transition-colors flex items-center justify-center"><MessageSquare className="w-4 h-4 mr-2" /> 针对此话题追问 AI</button></div>
          </div>
        </>
      )}
      {activeSpeakerInsight && (
        <>
          <div className="absolute inset-0 bg-black/40 z-30" onClick={() => setActiveSpeakerInsight(null)} />
          <div className="absolute bottom-0 left-0 right-0 z-40 bg-gray-900 border-t border-gray-700 rounded-t-3xl shadow-2xl animate-in slide-in-from-bottom duration-300 flex flex-col max-h-[70vh]">
            <div className="w-full flex justify-center pt-3 pb-1" onClick={() => setActiveSpeakerInsight(null)}><div className="w-12 h-1.5 bg-gray-700 rounded-full" /></div>
            <div className="px-6 py-4 flex justify-between items-center border-b border-gray-800"><div className="flex items-center space-x-3"><div className={`w-10 h-10 rounded-full border border-gray-700 flex items-center justify-center text-sm text-white font-bold ${activeSpeakerInsight.color}`}>{activeSpeakerInsight.name[0]}</div><div><div className="flex items-center text-blue-400 text-xs font-bold uppercase tracking-wider mb-0.5">{activeSpeakerInsight.inLibrary ? <span className="flex items-center"><CheckCircle2 className="w-3 h-3 mr-1 text-green-400" />声纹库已收录</span> : <span className="flex items-center"><User className="w-3 h-3 mr-1" />说话人观点透视</span>}</div><h3 className="text-lg font-bold text-white flex items-center">{activeSpeakerInsight.name}{activeSpeakerInsight.role && <span className="ml-2 text-xs font-normal text-gray-500 bg-gray-800 px-2 py-0.5 rounded-full">{activeSpeakerInsight.role}</span>}</h3></div></div><button onClick={() => setActiveSpeakerInsight(null)} className="p-1 rounded-full bg-gray-800 text-gray-400 hover:text-white"><X className="w-5 h-5" /></button></div>
            <div className="p-6 overflow-y-auto">{activeSpeakerInsight.summary ? <><div className="mb-6"><h4 className="text-gray-400 text-xs uppercase font-bold tracking-wider mb-2">核心观点总结</h4><p className="text-gray-200 text-sm leading-relaxed">{activeSpeakerInsight.summary}</p></div>{activeSpeakerInsight.quotes && activeSpeakerInsight.quotes.length > 0 && <div><h4 className="text-gray-400 text-xs uppercase font-bold tracking-wider mb-3 flex items-center"><Quote className="w-3 h-3 mr-1.5" />高光发言</h4><div className="space-y-3">{activeSpeakerInsight.quotes.map((quote, idx) => (<div key={idx} className="bg-gray-800/50 p-3 rounded-xl border-l-2 border-blue-500"><p className="text-sm text-gray-300 italic">"{quote}"</p></div>))}</div></div>}</> : <div className="text-center py-8 text-gray-500"><p>暂无该发言人的详细分析。</p></div>}</div>
            <div className="p-4 border-t border-gray-800 bg-gray-900 pb-8 space-y-3">
              <button
                className="w-full py-3 bg-gray-800 hover:bg-gray-700 text-white border border-gray-700 rounded-xl font-medium text-sm transition-colors flex items-center justify-center"
                onClick={() => setSpeakerShare(activeSpeakerInsight)}
              >
                <ShareIcon className="w-4 h-4 mr-2 text-blue-400" /> 分享此说话人的 Memo
              </button>
              {!activeSpeakerInsight.inLibrary ? (
                <button className="w-full py-3 bg-blue-600 hover:bg-blue-500 text-white rounded-xl font-medium text-sm transition-colors flex items-center justify-center shadow-lg shadow-blue-900/30">
                  <UserPlus className="w-4 h-4 mr-2" /> 添加至声纹库
                </button>
              ) : (
                <button className="w-full py-3 bg-gray-800 hover:bg-gray-700 text-white border border-gray-700 rounded-xl font-medium text-sm transition-colors flex items-center justify-center">
                  <MessageSquare className="w-4 h-4 mr-2 text-blue-400" />查看 {activeSpeakerInsight.name} 的所有发言
                </button>
              )}
            </div>
          </div>
        </>
      )}
      {speakerShare && (
        <>
          <div className="absolute inset-0 bg-black/50 z-50" onClick={() => setSpeakerShare(null)} />
          <div className="absolute inset-x-4 top-16 z-50 bg-gray-900 border border-gray-800 rounded-2xl shadow-2xl p-5 space-y-4">
            <div className="flex items-center justify-between">
              <div>
                <div className="text-xs text-blue-300 uppercase tracking-wider">分享说话人 Memo</div>
                <div className="text-white font-bold text-lg">{speakerShare.name}</div>
              </div>
              <button onClick={() => setSpeakerShare(null)} className="p-2 rounded-full bg-gray-800 text-gray-400 hover:text-white">
                <X className="w-4 h-4" />
              </button>
            </div>
            <div className="bg-white text-gray-900 rounded-2xl overflow-hidden shadow-lg border border-gray-200 relative">
              <div className="p-5 space-y-4">
                <div className="flex justify-between items-start">
                  <div>
                    <div className="text-[10px] font-bold uppercase tracking-widest text-gray-500">Hemory Memo</div>
                    <h3 className="text-2xl font-bold leading-snug">{speakerShare.name}</h3>
                    {speakerShare.role && <div className="text-xs text-gray-500 mt-1">{speakerShare.role}</div>}
                  </div>
                  <div className={`w-12 h-12 rounded-full flex items-center justify-center text-white font-bold ${speakerShare.color || 'bg-blue-500'}`}>
                    {speakerShare.name?.[0] || 'S'}
                  </div>
                </div>
                <div className="bg-gray-50 border border-gray-200 rounded-xl p-3 text-sm leading-relaxed">
                  <div className="text-[11px] font-semibold text-gray-500 uppercase mb-1">核心观点总结</div>
                  <div className="text-gray-800">{speakerShare.summary || '暂无摘要，稍后补充。'}</div>
                </div>
                {speakerShare.quotes?.length > 0 && (
                  <div className="space-y-2">
                    <div className="text-[11px] font-semibold text-gray-500 uppercase">高光发言</div>
                    <div className="space-y-2">
                      {speakerShare.quotes.slice(0, 2).map((q, idx) => (
                        <div key={idx} className="border border-gray-200 rounded-xl p-3 bg-white shadow-[0_4px_20px_rgba(0,0,0,0.03)]">
                          <p className="text-sm text-gray-800 leading-relaxed italic">“{q}”</p>
                        </div>
                      ))}
                    </div>
                  </div>
                )}
              </div>
              <div className="flex items-center justify-between bg-gray-50 border-t border-gray-200 px-5 py-3">
                <div>
                  <div className="text-sm font-bold text-gray-900">Hemory</div>
                  <div className="text-[11px] text-gray-500">倾听·记录·分享</div>
                </div>
                <div className="w-14 h-14 bg-white border border-gray-300 rounded-lg flex items-center justify-center shadow-sm">
                  <QrCode className="w-9 h-9 text-gray-800" />
                </div>
              </div>
            </div>
            <div className="flex items-center justify-end gap-2">
              <button onClick={() => setSpeakerShare(null)} className="px-3 py-2 rounded-xl border border-gray-700 text-gray-300 hover:bg-gray-800 text-sm">取消</button>
              <button onClick={() => setSpeakerShare(null)} className="px-3 py-2 rounded-xl bg-blue-600 hover:bg-blue-500 text-white text-sm">保存图片</button>
            </div>
          </div>
        </>
      )}
    </div>
  );
};

export default CalendarView;
