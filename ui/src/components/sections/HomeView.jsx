import React, { useState, useMemo, useEffect } from 'react';
import { Zap, Plus, X, Clock, ChevronRight, Mic, Edit2, Trash2, BellRing, Sparkles, Loader2, Menu, Calendar, Square } from 'lucide-react';
import { callGeminiAPI } from '../../services/gemini';
import CassetteRecorder from '../atoms/CassetteRecorder';
import { Inspect } from '../atoms/ComponentInspector';

const PIXELS_PER_MINUTE = 0.8;
const HOUR_HEIGHT = 60 * PIXELS_PER_MINUTE;

const MOCK_CURRENT_HOUR = 13;
const MOCK_CURRENT_MINUTE = 45;

const INITIAL_EVENTS = [
  {
    id: 1,
    startTime: '10:30',
    durationMinutes: 45,
    durationDisplay: '45:20',
    type: 'review',
    title: '产品需求评审会 - V2.0',
    tags: ['# ECHO APP V2.0 改版', 'REVIEW'],
    highlight: '4 个高能时刻',
    visualType: 'waveform',
    participants: [],
  },
  {
    id: 2,
    startTime: '12:30',
    durationMinutes: 25,
    durationDisplay: '20:15',
    type: 'chat',
    title: '午餐闲聊：AI 的未来',
    tags: ['#电影推荐', '#热门节目', '#书籍摘录'],
    tagLabel: 'FREE FLOW',
    visualType: 'avatars',
    participants: [
      { name: 'Alex', color: 'bg-blue-500' },
      { name: 'Me', color: 'bg-indigo-500' }
    ],
  },
  {
    id: 3,
    startTime: '16:00',
    durationMinutes: 60,
    durationDisplay: '1h 05m',
    type: 'review',
    title: '硬件堆叠架构初审',
    tags: ['# ECHO APP V2.0 改版', 'REVIEW'],
    highlight: '2 个高能时刻',
    visualType: 'waveform',
    participants: [],
  }
];

const timeToMinutes = (timeStr) => {
  const [h, m] = timeStr.split(':').map(Number);
  return h * 60 + m;
};

const getEndTime = (startTime, durationMinutes) => {
  const startMin = timeToMinutes(startTime);
  const endMin = startMin + durationMinutes;
  const h = Math.floor(endMin / 60);
  const m = endMin % 60;
  return `${h.toString().padStart(2, '0')}:${m.toString().padStart(2, '0')}`;
};

const InsightModal = ({ isOpen, onClose, events }) => {
  const [loading, setLoading] = useState(false);
  const [insight, setInsight] = useState("");

  useEffect(() => {
    if (isOpen && events.length > 0) {
      setLoading(true);
      const prompt = `分析以下今日日程：${JSON.stringify(events.map(e => ({time: e.startTime, title: e.title, type: e.type})))}。
      当前时间是 ${MOCK_CURRENT_HOUR}:${MOCK_CURRENT_MINUTE}。
      请生成一段简短的中文日报摘要（Daily Insight）。包含：
      1. 今日繁忙程度评估 (Emoji)。
      2. 接下来最重要的事项。
      3. 针对今日空闲时间段的一个具体健康或效率建议。
      保持语气专业且令人鼓舞。不超过 150 字。`;
      
      callGeminiAPI(prompt).then(res => {
        setInsight(res || "AI 暂时无法响应");
        setLoading(false);
      });
    }
  }, [isOpen, events]);

  if (!isOpen) return null;

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center px-6 animate-in fade-in duration-200">
      <div className="absolute inset-0 bg-black/60 backdrop-blur-sm" onClick={onClose}></div>
      <div className="relative w-full max-w-sm bg-[#1A1A26] rounded-[2rem] p-6 shadow-2xl border border-blue-500/20 scale-100 animate-in zoom-in-95 duration-200">
        <div className="flex justify-between items-center mb-4">
          <div className="flex items-center gap-2 text-blue-400 font-bold text-lg">
            <Sparkles size={20} />
            AI 每日洞察
          </div>
          <Inspect name="CloseButton" inline><button onClick={onClose} className="text-gray-500 hover:text-white"><X size={20} /></button></Inspect>
        </div>
        <div className="min-h-[100px] text-gray-300 text-sm leading-relaxed">
          {loading ? (
            <div className="flex flex-col items-center justify-center h-24 gap-3 text-gray-500">
              <Loader2 className="animate-spin" size={24} />
              <span>Gemini 正在分析你的时间流...</span>
            </div>
          ) : (
            <div dangerouslySetInnerHTML={{__html: insight.replace(/\n/g, '<br/>')}} />
          )}
        </div>
        <div className="mt-6">
          <Inspect name="GotItButton" inline>
            <button onClick={onClose} className="w-full bg-blue-600/20 hover:bg-blue-600/30 text-blue-400 py-2.5 rounded-xl font-medium transition-colors text-sm">
              知道了
            </button>
          </Inspect>
        </div>
      </div>
    </div>
  );
};

const Header = ({ onOpenInsight, onOpenSidebar, onOpenCalendar, isRecording, onToggleRecording }) => (
  <div className="flex items-center justify-between px-6 py-6 sticky top-0 z-20 bg-[#05050A]/90 backdrop-blur-md">
    <Inspect name="MenuButton" inline>
      <button 
        onClick={onOpenSidebar}
        className="w-10 h-10 rounded-full bg-white/10 backdrop-blur-md border border-white/20 flex items-center justify-center text-white hover:bg-white/20 transition-colors"
      >
        <Menu className="w-5 h-5" />
      </button>
    </Inspect>
    <Inspect name="TodayLabel" inline>
      <div className="text-blue-400 font-medium text-sm flex items-center gap-2">
        <span className="w-1.5 h-1.5 rounded-full bg-blue-500"></span>
        今天
      </div>
    </Inspect>
    <div className="flex items-center space-x-3">
      <Inspect name="CalendarButton" inline>
        <button 
          onClick={onOpenCalendar}
          className="w-10 h-10 rounded-full bg-white/10 backdrop-blur-md border border-white/20 flex items-center justify-center text-white hover:bg-white/20 transition-colors"
        >
          <Calendar className="w-5 h-5" />
        </button>
      </Inspect>
      <Inspect name="RecordButton" inline>
        <button 
          onClick={onToggleRecording}
          className={`w-10 h-10 rounded-full backdrop-blur-md border flex items-center justify-center text-white transition-all shadow-lg ${isRecording ? 'bg-red-500 border-red-400 shadow-red-900/50 animate-pulse' : 'bg-blue-600/90 border-blue-400/50 hover:bg-blue-500 shadow-blue-900/30'}`}
        >
          {isRecording ? <Square className="w-4 h-4 fill-white" /> : <Mic className="w-5 h-5" />}
        </button>
      </Inspect>
    </div>
  </div>
);

const AudioWaveform = ({ colorClass = "bg-red-400" }) => {
  const bars = [20, 40, 30, 60, 80, 50, 30, 20, 40, 50, 70, 90, 60, 30, 20, 40, 30];
  return (
    <div className="flex items-end gap-[3px] h-12 w-full mt-4" style={{ maskImage: 'linear-gradient(to bottom, black 80%, transparent 100%)', WebkitMaskImage: 'linear-gradient(to bottom, black 80%, transparent 100%)' }}>
      {bars.map((h, i) => (
        <div 
          key={i} 
          className={`w-1.5 rounded-t-sm ${[4,5,10,11].includes(i) ? colorClass + ' shadow-[0_0_8px_rgba(248,113,113,0.6)]' : 'bg-gray-700/50'}`}
          style={{ height: `${h}%` }}
        ></div>
      ))}
    </div>
  );
};

const ScheduleModal = ({ isOpen, onClose, initialHour, onConfirm }) => {
  const [title, setTitle] = useState('');
  const [isAutoRecord, setIsAutoRecord] = useState(false);
  const [isPolishing, setIsPolishing] = useState(false);
  
  useEffect(() => {
    if (isOpen) {
      setTitle('');
      setIsAutoRecord(false);
      setIsPolishing(false);
    }
  }, [isOpen]);

  if (!isOpen) return null;

  const startStr = `${initialHour.toString().padStart(2, '0')}:00`;
  const endStr = `${(initialHour + 1).toString().padStart(2, '0')}:00`;

  const handleMagicPolish = async () => {
    if (!title.trim()) return;
    setIsPolishing(true);
    
    const prompt = `User input: "${title}". 
    You are a professional executive assistant. 
    Polish this meeting title to be professional and concise in Chinese. 
    Output only the polished title, nothing else.`;

    const result = await callGeminiAPI(prompt);
    if (result) {
      setTitle(result.trim());
    }
    setIsPolishing(false);
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center px-6 animate-in fade-in duration-200">
      <div className="absolute inset-0 bg-black/60 backdrop-blur-sm" onClick={onClose}></div>
      <div className="relative w-full max-w-sm bg-[#151520] rounded-[2rem] p-6 shadow-2xl border border-white/10 scale-100 animate-in zoom-in-95 duration-200">
        <div className="flex justify-between items-center mb-6">
          <div className="flex items-center gap-2 text-white font-bold text-lg">
            <BellRing size={20} className="text-blue-500" />
            新建录音预约
          </div>
          <button onClick={onClose} className="text-gray-500 hover:text-white transition-colors">
            <X size={20} />
          </button>
        </div>

        <div className="flex items-center gap-2 text-gray-400 text-sm mb-4 justify-center">
          <Clock size={14} />
          <span>2025年12月13日星期六</span>
        </div>

        <div className="bg-[#1A1A26] rounded-xl p-4 mb-2 border border-white/5 relative group">
          <input 
            type="text" 
            placeholder="输入想法，例如：'和设计聊聊配色'..." 
            className="w-full bg-transparent text-white placeholder-gray-500 outline-none text-base pr-8"
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            autoFocus
            disabled={isPolishing}
          />
          {title.trim().length > 2 && (
            <button 
              onClick={handleMagicPolish}
              disabled={isPolishing}
              className="absolute right-3 top-1/2 -translate-y-1/2 text-purple-400 hover:text-purple-300 transition-colors disabled:opacity-50"
              title="魔法润色"
            >
              {isPolishing ? <Loader2 size={16} className="animate-spin"/> : <Sparkles size={16} />}
            </button>
          )}
        </div>
        <div className="mb-6 text-[10px] text-gray-500 flex justify-end px-1">
          {title.trim().length > 2 ? "点击 ✨ 让 AI 帮你润色标题" : "输入内容以启用 AI 润色"}
        </div>

        <div className="mb-2">
          <div className="text-xs text-gray-500 mb-2 font-medium">时间设定</div>
          <div className="flex items-center gap-3">
            <div className="flex-1 bg-[#1A1A26] rounded-xl h-12 flex items-center justify-between px-3 border border-white/5 text-white font-mono">
              {startStr}
              <Clock size={14} className="text-gray-500" />
            </div>
            <div className="text-gray-600">-</div>
            <div className="flex-1 bg-[#1A1A26] rounded-xl h-12 flex items-center justify-between px-3 border border-white/5 text-white font-mono">
              {endStr}
              <Clock size={14} className="text-gray-500" />
            </div>
          </div>
        </div>

        <div className="flex justify-between items-center py-4 border-b border-white/5 mb-4">
          <span className="text-gray-300 text-sm">重复预约</span>
          <div className="flex items-center gap-1 text-gray-500 text-sm">
            永不
            <ChevronRight size={14} />
          </div>
        </div>

        <div className="mb-8">
          <div className="flex justify-between items-center mb-1">
            <span className="text-white font-medium">设备自动录音</span>
            <div 
              className={`w-12 h-7 rounded-full p-1 cursor-pointer transition-colors duration-300 ${isAutoRecord ? 'bg-white' : 'bg-gray-700'}`}
              onClick={() => setIsAutoRecord(!isAutoRecord)}
            >
              <div className={`w-5 h-5 bg-black rounded-full shadow-md transform transition-transform duration-300 ${isAutoRecord ? 'translate-x-5' : 'translate-x-0'}`}></div>
            </div>
          </div>
          <a href="#" className="text-blue-500 text-xs flex items-center gap-1">
            查看支持的设备 <ChevronRight size={10} />
          </a>
        </div>

        <div className="flex gap-3">
          <Inspect name="CancelButton" inline>
            <button onClick={onClose} className="flex-1 bg-[#252530] text-gray-300 py-3 rounded-xl font-medium hover:bg-[#2A2A35] transition-colors">
              取消
            </button>
          </Inspect>
          <Inspect name="ConfirmButton" inline>
            <button 
              onClick={() => { 
                const finalTitle = title.trim() || "新会议预约";
                onConfirm(finalTitle, isAutoRecord); 
              }}
              className="flex-1 bg-blue-600 text-white py-3 rounded-xl font-medium shadow-[0_0_20px_rgba(37,99,235,0.4)] hover:bg-blue-500 active:scale-95 transition-all"
            >
              确认预约
            </button>
          </Inspect>
        </div>
      </div>
    </div>
  );
};

const SessionCard = ({ event, onClick }) => {
  const isScheduled = event.type === 'scheduled';

  if (isScheduled) {
    const endTime = getEndTime(event.startTime, event.durationMinutes);
    return (
      <div 
        className="relative w-full overflow-hidden rounded-2xl bg-[#15151F] p-5 shadow-lg border border-white/5 group hover:border-white/10 transition-colors cursor-pointer"
        onClick={onClick}
      >
        <div className="flex justify-between items-start mb-2">
          <div className="flex items-center gap-3">
            <span className="bg-[#252535] text-gray-300 px-2 py-1 rounded text-xs font-medium tracking-wide">待录音</span>
            <div className="flex items-center gap-1.5 text-gray-400 text-sm font-mono">
              <Clock size={14} className="text-gray-500" />
              <span>{event.startTime} - {endTime}</span>
            </div>
          </div>
          <div className="flex gap-4">
            <Inspect name="EditButton" inline><button className="text-gray-600 hover:text-white transition-colors"><Edit2 size={16} /></button></Inspect>
            <Inspect name="DeleteButton" inline><button className="text-gray-600 hover:text-red-400 transition-colors"><Trash2 size={16} /></button></Inspect>
          </div>
        </div>
        <h3 className="text-2xl font-bold text-white mt-3 mb-4 tracking-tight">{event.title}</h3>
        {event.autoRecord && (
          <div className="inline-flex items-center gap-2 px-4 py-2 rounded-full bg-[#2A1515] border border-red-500/20 text-red-400 text-sm font-medium">
            <Mic size={14} className="fill-red-400/20" />
            <span>设备自动录音已开启</span>
          </div>
        )}
      </div>
    );
  }

  const isReview = event.type === 'review';
  let theme = {
    border: isReview ? 'hover:shadow-[0_0_20px_rgba(239,68,68,0.15)]' : 'hover:shadow-[0_0_20px_rgba(99,102,241,0.15)]',
    tagBg: isReview ? 'text-orange-200 bg-orange-900/20 border-orange-500/30' : 'text-indigo-200 bg-indigo-900/20 border-indigo-500/30',
    typePill: isReview ? 'bg-blue-900/40 text-blue-300' : 'bg-purple-900/40 text-purple-300',
    wave: isReview ? "bg-red-400" : "bg-purple-400"
  };

  return (
    <div 
      className={`relative overflow-hidden rounded-2xl p-5 w-full bg-[#12121A] border border-white/5 shadow-[0_4px_20px_-4px_rgba(0,0,0,0.5)] ${theme.border} transition-all duration-300 cursor-pointer`}
      onClick={onClick}
    >
      <div className="flex justify-between items-start mb-3">
        <div className="flex flex-col gap-2">
          {event.tags[0] && (
            <div className={`self-start px-3 py-1 rounded-full text-[10px] font-bold tracking-wider uppercase flex items-center gap-1 border ${theme.tagBg}`}>
              {event.tags[0]} {isReview && <span className="ml-1 text-xs">&#8250;</span>}
            </div>
          )}
          <div className="flex items-center gap-2 text-xs font-semibold text-gray-400">
            <span className={`px-1.5 py-0.5 rounded text-[10px] ${theme.typePill}`}>{isReview ? 'REVIEW' : 'FREE FLOW'}</span>
          </div>
        </div>
      </div>
      <h3 className="text-xl font-bold text-white mb-2 tracking-tight leading-snug">{event.title}</h3>
      {event.highlight && (
        <div className="flex items-center gap-1.5 text-xs text-red-400 font-medium mb-4">
          <Zap size={12} className="fill-red-400" /> {event.highlight}
        </div>
      )}
      <div className="mt-4">
        {event.visualType === 'waveform' ? (
          <div className="relative">
            <AudioWaveform colorClass={theme.wave} />
            <div className="flex items-center gap-3 mt-4">
              <div className="flex gap-1">
                {['A','S','L'].map((l, idx) => (
                  <div key={l} className={`w-6 h-6 rounded-full flex items-center justify-center text-[9px] font-bold text-white ${idx===0?'bg-blue-500': idx===1?'bg-purple-500':'bg-yellow-500'}`}>{l}</div>
                ))}
              </div>
              <div className="flex-1 h-1.5 bg-gray-800 rounded-full overflow-hidden">
                <div className="w-2/3 h-full bg-gradient-to-r from-blue-500 via-purple-500 to-orange-500 rounded-full"></div>
              </div>
              <span className="text-xs font-mono text-gray-400">{event.durationDisplay}</span>
            </div>
          </div>
        ) : event.visualType === 'avatars' ? (
          <div className="flex flex-col items-center justify-center py-4 relative">
            <div className="absolute inset-0 bg-gradient-to-r from-blue-500/5 via-purple-500/5 to-transparent rounded-xl"></div>
            <div className="flex items-center gap-8 mb-4 z-10">
              {event.participants.map((p, i) => (
                <div key={i} className="flex flex-col items-center gap-2">
                  <div className={`w-14 h-14 rounded-full ${p.color} flex items-center justify-center text-white font-bold text-lg shadow-lg ring-4 ring-[#12121A]`}>{p.name[0]}</div>
                  <span className="text-xs text-gray-400">{p.name}</span>
                </div>
              ))}
            </div>
            <div className="flex w-full justify-between items-end mt-2 z-10">
              <div className="flex gap-2">
                {event.tags.map((t, i) => (
                  <span key={i} className="px-2 py-1 rounded-lg bg-gray-800/50 text-gray-400 text-[10px] border border-gray-700/50">{t}</span>
                ))}
              </div>
              <span className="text-xs font-mono text-gray-300">{event.durationDisplay}</span>
            </div>
          </div>
        ) : <div className="h-4"></div>}
      </div>
    </div>
  );
};

const HourRow = ({ hour, height = HOUR_HEIGHT, showLine = true, onClick, isPast }) => (
  <div 
    onClick={isPast ? undefined : onClick}
    className={`flex w-full relative group shrink-0 transition-colors duration-200 
      ${isPast ? 'opacity-40 cursor-default' : 'cursor-pointer hover:bg-white/[0.02]'}`} 
    style={{ height: `${height}px` }}
  >
    <div className="w-14 flex-shrink-0 text-sm font-medium text-gray-600 font-mono pt-0 leading-none group-hover:text-gray-400 transition-colors">
      {`${hour.toString().padStart(2, '0')}:00`}
    </div>
    {showLine && (
      <div className="flex-grow relative top-[6px] ml-4 flex items-center">
        <div className="w-full border-t border-gray-800/60 group-hover:border-gray-700 transition-colors"></div>
        {!isPast && (
          <div className="absolute left-1/2 -translate-x-1/2 opacity-0 group-hover:opacity-100 transition-all duration-200 bg-[#1A1A24] text-blue-400 border border-blue-500/30 rounded-full p-1 shadow-lg transform translate-y-[-50%]">
            <Plus size={14} />
          </div>
        )}
      </div>
    )}
  </div>
);

const TimeFlowLayout = ({ events, onHourClick, onMeetingClick }) => {
  const timelineItems = useMemo(() => {
    const items = [];
    let currentHour = 8;
    const endHour = 18;
    const sortedEvents = [...events].sort((a, b) => timeToMinutes(a.startTime) - timeToMinutes(b.startTime));
    let eventIndex = 0;

    while (currentHour <= endHour) {
      const currentHourMinutes = currentHour * 60;
      const nextHourMinutes = (currentHour + 1) * 60;
      let hasEventProcessed = false;

      if (eventIndex < sortedEvents.length) {
        const event = sortedEvents[eventIndex];
        const eventStartMinutes = timeToMinutes(event.startTime);

        if (eventStartMinutes >= currentHourMinutes && eventStartMinutes < nextHourMinutes) {
          const gapMinutes = eventStartMinutes - currentHourMinutes;
          if (gapMinutes > 0) {
            items.push({ 
              type: 'hour-gap', 
              value: currentHour, 
              height: gapMinutes * PIXELS_PER_MINUTE,
              isPast: currentHour < MOCK_CURRENT_HOUR
            });
          }
          items.push({ type: 'card', data: event });
          const eventEndMinutes = eventStartMinutes + event.durationMinutes;
          currentHour = Math.ceil(eventEndMinutes / 60);
          eventIndex++;
          hasEventProcessed = true;
          continue; 
        }
      }

      if (!hasEventProcessed) {
        items.push({ 
          type: 'hour-standard', 
          value: currentHour, 
          height: HOUR_HEIGHT,
          isPast: currentHour < MOCK_CURRENT_HOUR 
        });
        currentHour++;
      }
    }
    return items;
  }, [events]);

  return (
    <div className="flex flex-col w-full pb-32 px-6 relative">
      {timelineItems.map((item, index) => {
        const isCurrentHourRow = item.value === MOCK_CURRENT_HOUR;
        const showCurrentTimeLine = isCurrentHourRow && (item.type === 'hour-standard' || item.type === 'hour-gap');

        return (
          <div key={`container-${index}`} className="relative w-full">
            {showCurrentTimeLine && (
              <div 
                className="absolute w-full z-10 flex items-center pointer-events-none"
                style={{ top: `${MOCK_CURRENT_MINUTE * PIXELS_PER_MINUTE}px` }}
              >
                <div className="w-14 flex-shrink-0 flex justify-start">
                  <span className="bg-red-500 text-white text-xs font-bold px-1.5 py-0.5 rounded shadow-lg font-mono leading-none">
                    {`${MOCK_CURRENT_HOUR}:${MOCK_CURRENT_MINUTE}`}
                  </span>
                </div>
                <div className="flex-grow border-t border-red-500 border-solid relative ml-4 flex items-center shadow-[0_0_10px_rgba(239,68,68,0.5)]">
                  <div className="w-2 h-2 rounded-full bg-red-500 absolute -left-1"></div>
                </div>
              </div>
            )}

            {item.type === 'hour-standard' ? (
              <HourRow 
                hour={item.value} 
                height={item.height} 
                onClick={() => onHourClick(item.value)} 
                isPast={item.isPast}
              />
            ) : item.type === 'hour-gap' ? (
              <HourRow 
                hour={item.value} 
                height={item.height} 
                showLine={true} 
                isPast={item.isPast}
                onClick={() => {}}
              />
            ) : (
              <div className="flex flex-col w-full mb-8">
                {item.data.type !== 'scheduled' && (
                  <div className="text-sm font-medium text-gray-500 font-mono mb-2 pl-0">{item.data.startTime}</div>
                )}
                <div className="flex-grow relative w-full">
                  <Inspect name="SessionCard">
                    <SessionCard event={item.data} onClick={() => onMeetingClick && onMeetingClick(item.data)} />
                  </Inspect>
                </div>
              </div>
            )}
          </div>
        );
      })}

      <div className="flex w-full h-12">
        <div className="w-14 text-sm font-medium text-gray-600 font-mono">18:00</div>
        <div className="flex-grow border-t border-gray-800/60 mt-2 ml-4"></div>
      </div>
    </div>
  );
};

const HomeView = ({ setIsSidebarOpen, setCurrentView, isRecording, toggleRecording, onMeetingClick }) => {
  const [events, setEvents] = useState(INITIAL_EVENTS);
  const [modalData, setModalData] = useState({ isOpen: false, hour: 8 });
  const [isInsightOpen, setIsInsightOpen] = useState(false);

  const handleHourClick = (hour) => {
    if (hour < MOCK_CURRENT_HOUR) return;
    setModalData({ isOpen: true, hour });
  };
  
  const handleCloseModal = () => setModalData(prev => ({ ...prev, isOpen: false }));
  
  const handleConfirmSchedule = (title, isAutoRecord) => {
    const newEvent = {
      id: Date.now(),
      startTime: `${modalData.hour.toString().padStart(2, '0')}:00`,
      durationMinutes: 60,
      durationDisplay: '1h',
      type: 'scheduled',
      title: title,
      tags: [],
      highlight: null,
      visualType: 'none',
      participants: [],
      autoRecord: isAutoRecord
    };
    setEvents(prev => [...prev, newEvent]);
    handleCloseModal();
  };

  return (
    <div className="min-h-full bg-[#05050A] text-white font-sans selection:bg-blue-500/30">
      <div className="relative min-h-full">
        <div className="absolute top-0 right-0 w-64 h-64 bg-blue-600/10 rounded-full blur-[100px] pointer-events-none"></div>
        <div className="absolute bottom-1/3 left-[-50px] w-80 h-80 bg-purple-600/10 rounded-full blur-[120px] pointer-events-none"></div>
        
        <Inspect name="Header">
          <Header 
            onOpenInsight={() => setIsInsightOpen(true)} 
            onOpenSidebar={() => setIsSidebarOpen(true)} 
            onOpenCalendar={() => setCurrentView('calendar')}
            isRecording={isRecording}
            onToggleRecording={toggleRecording}
          />
        </Inspect>
        
        <main className="relative z-10 mt-2">
          {isRecording && (
            <div className="px-6 mb-4">
              <Inspect name="CassetteRecorder">
                <CassetteRecorder />
              </Inspect>
            </div>
          )}
          <Inspect name="TimeFlowLayout">
            <TimeFlowLayout events={events} onHourClick={handleHourClick} onMeetingClick={onMeetingClick} />
          </Inspect>
        </main>
        
        <Inspect name="ScheduleModal">
          <ScheduleModal isOpen={modalData.isOpen} initialHour={modalData.hour} onClose={handleCloseModal} onConfirm={handleConfirmSchedule} />
        </Inspect>
        
        <Inspect name="InsightModal">
          <InsightModal isOpen={isInsightOpen} onClose={() => setIsInsightOpen(false)} events={events} />
        </Inspect>
      </div>
    </div>
  );
};

export default HomeView;
