import React, { useState } from 'react';
import {
  MoreHorizontal,
  Copy,
  Bookmark,
  Printer,
  X,
  Clock,
  Sparkles,
  LayoutDashboard,
  Palette,
  ListTodo,
  BrainCircuit,
  QrCode,
  Download,
  MessageCircle,
  Mail,
  Slack,
  CalendarCheck,
  Calendar,
  BellPlus,
  ExternalLink,
  Loader2,
  Link as LinkIcon,
  ChevronRight,
} from 'lucide-react';
import ToggleSwitch from '../../atoms/ToggleSwitch';

export const SystemShareSheet = ({ isOpen, onClose }) => {
  if (!isOpen) return null;
  return (
    <div className="absolute inset-0 z-[100] bg-black/40 backdrop-blur-[1px] flex items-end justify-center animate-in fade-in duration-200" onClick={onClose}>
      <div
        className="w-full max-w-sm bg-gray-800/90 backdrop-blur-xl rounded-t-2xl p-4 pb-8 flex flex-col gap-4 animate-in slide-in-from-bottom duration-300"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="flex gap-6 overflow-x-auto no-scrollbar pb-2 border-b border-gray-700/50">
          <div className="flex flex-col items-center gap-1 min-w-[60px]"><div className="w-14 h-14 bg-white rounded-xl flex items-center justify-center shadow-md"><img src="https://upload.wikimedia.org/wikipedia/commons/thumb/c/ca/IOS_logo_2024.svg/1200px-IOS_logo_2024.svg.png" alt="AirDrop" className="w-10 h-10" /></div><span className="text-[10px] text-white">AirDrop</span></div>
          <div className="flex flex-col items-center gap-1 min-w-[60px]"><div className="w-14 h-14 bg-green-500 rounded-xl flex items-center justify-center shadow-md"><MessageCircle className="w-8 h-8 text-white" /></div><span className="text-[10px] text-white">Messages</span></div>
          <div className="flex flex-col items-center gap-1 min-w-[60px]"><div className="w-14 h-14 bg-blue-500 rounded-xl flex items-center justify-center shadow-md"><Mail className="w-8 h-8 text-white" /></div><span className="text-[10px] text-white">Mail</span></div>
          <div className="flex flex-col items-center gap-1 min-w-[60px]"><div className="w-14 h-14 bg-[#4A154B] rounded-xl flex items-center justify-center shadow-md"><Slack className="w-8 h-8 text-white" /></div><span className="text-[10px] text-white">Slack</span></div>
          <div className="flex flex-col items-center gap-1 min-w-[60px]"><div className="w-14 h-14 bg-gray-600 rounded-xl flex items-center justify-center shadow-md"><MoreHorizontal className="w-8 h-8 text-white" /></div><span className="text-[10px] text-white">More</span></div>
        </div>
        <div className="flex flex-col bg-gray-700/50 rounded-xl overflow-hidden">
          <button className="flex items-center justify-between p-3.5 hover:bg-gray-600/50 transition-colors active:bg-gray-600">
            <span className="text-white text-sm">Copy</span>
            <Copy className="w-5 h-5 text-white" />
          </button>
          <div className="h-[1px] bg-gray-600/50 mx-3.5" />
          <button className="flex items-center justify-between p-3.5 hover:bg-gray-600/50 transition-colors active:bg-gray-600">
            <span className="text-white text-sm">Add to Reading List</span>
            <Bookmark className="w-5 h-5 text-white" />
          </button>
          <div className="h-[1px] bg-gray-600/50 mx-3.5" />
          <button className="flex items-center justify-between p-3.5 hover:bg-gray-600/50 transition-colors active:bg-gray-600">
            <span className="text-white text-sm">Print</span>
            <Printer className="w-5 h-5 text-white" />
          </button>
        </div>
        <button onClick={onClose} className="w-full py-3 bg-gray-700/80 hover:bg-gray-600/80 text-white font-semibold rounded-xl transition-colors active:bg-gray-600">Cancel</button>
      </div>
    </div>
  );
};

export const FullCalendarModal = ({ isOpen, onClose, selectedDate, onSelectDate, centerDate, onChangeMonth, bookedDates }) => {
  const [viewDate, setViewDate] = useState(centerDate || new Date());
  React.useEffect(() => { setViewDate(centerDate || new Date()); }, [centerDate, isOpen]);
  if (!isOpen) return null;
  const weekDays = ['日', '一', '二', '三', '四', '五', '六'];

  const startOfMonth = new Date(viewDate.getFullYear(), viewDate.getMonth(), 1);
  const startDay = startOfMonth.getDay();
  const daysInMonth = new Date(viewDate.getFullYear(), viewDate.getMonth() + 1, 0).getDate();
  const daysGrid = [];
  for (let i = 0; i < startDay; i++) {
    daysGrid.push(null);
  }
  for (let d = 1; d <= daysInMonth; d++) {
    daysGrid.push(new Date(viewDate.getFullYear(), viewDate.getMonth(), d));
  }
  while (daysGrid.length % 7 !== 0) daysGrid.push(null);

  const changeMonth = (delta) => {
    const newDate = new Date(viewDate);
    newDate.setMonth(newDate.getMonth() + delta);
    setViewDate(newDate);
    onChangeMonth && onChangeMonth(newDate);
  };

  return (
    <div className="absolute inset-0 z-50 bg-gray-950/95 backdrop-blur-md flex flex-col animate-in fade-in duration-300">
      <div className="p-6 flex items-center justify-between">
        <div className="flex items-center gap-2">
          <button onClick={() => changeMonth(-1)} className="p-2 rounded-full bg-gray-800 text-white hover:bg-gray-700"><ChevronRight className="w-4 h-4 rotate-180" /></button>
          <div className="text-white font-bold text-lg">{viewDate.getFullYear()}年 {viewDate.getMonth() + 1}月</div>
          <button onClick={() => changeMonth(1)} className="p-2 rounded-full bg-gray-800 text-white hover:bg-gray-700"><ChevronRight className="w-4 h-4" /></button>
        </div>
        <button onClick={onClose} className="p-2 bg-gray-800 rounded-full text-white hover:bg-gray-700"><X className="w-5 h-5" /></button>
      </div>
      <div className="flex-1 overflow-y-auto px-4 pb-10">
        <div className="grid grid-cols-7 gap-2 mb-2 text-center">{weekDays.map((d) => <div key={d} className="text-gray-500 text-xs font-bold py-2">{d}</div>)}</div>
        <div className="grid grid-cols-7 gap-y-4 gap-x-2">
          {daysGrid.map((d, i) => {
            if (!d) return <div key={`empty-${i}`} />;
            const isSelected = d.toDateString() === new Date(selectedDate).toDateString();
            const isToday = d.toDateString() === new Date().toDateString();
            const hasBooked = bookedDates && bookedDates.has(d.toDateString());
            return (
              <div key={i} onClick={() => onSelectDate(d)} className="flex flex-col items-center justify-center cursor-pointer relative">
                <div className={`w-10 h-10 flex items-center justify-center rounded-full text-sm font-bold transition-all ${isSelected ? 'bg-blue-600 text-white shadow-lg shadow-blue-900/50 scale-110' : isToday ? 'bg-gray-800 text-blue-400 border border-blue-500/30' : 'text-gray-400 hover:bg-gray-800'}`}>{d.getDate()}</div>
                {isToday && <div className="w-1 h-1 bg-blue-500 rounded-full mt-1" />}
                {hasBooked && <div className="absolute top-1 right-1 w-2 h-2 bg-red-500 rounded-full" title="待录制" />}
              </div>
            );
          })}
        </div>
      </div>
    </div>
  );
};

export const AnalysisModal = ({ isOpen, onClose, title, content, isLoading }) => {
  if (!isOpen) return null;
  return (
    <div className="absolute inset-0 z-50 bg-black/80 backdrop-blur-sm flex items-center justify-center p-4 animate-in fade-in duration-200">
      <div className="bg-gray-900 border border-gray-700 w-full max-w-lg max-h-[80vh] rounded-3xl shadow-2xl flex flex-col overflow-hidden animate-in slide-in-from-bottom-4 duration-300">
        <div className="p-5 border-b border-gray-800 flex justify-between items-center bg-gray-900/50">
          <h3 className="text-white font-bold flex items-center gap-2"><Sparkles className="w-4 h-4 text-blue-400" />{title}</h3>
          <button onClick={onClose} className="p-1 rounded-full hover:bg-gray-800 text-gray-400 transition-colors"><X className="w-5 h-5" /></button>
        </div>
        <div className="p-6 overflow-y-auto">
          {isLoading ? (
            <div className="flex flex-col items-center justify-center py-10 space-y-4">
              <Loader2 className="w-8 h-8 text-blue-500 animate-spin" />
              <p className="text-gray-400 text-sm animate-pulse">AI 正在深度分析中...</p>
            </div>
          ) : (
            <div className="prose prose-invert prose-sm max-w-none text-gray-300 leading-relaxed whitespace-pre-wrap">{content}</div>
          )}
        </div>
        <div className="p-4 border-t border-gray-800 bg-gray-900/50 flex justify-end">
          <button onClick={onClose} className="px-4 py-2 bg-gray-800 hover:bg-gray-700 text-white text-xs font-medium rounded-lg transition-colors">关闭</button>
        </div>
      </div>
    </div>
  );
};

export const SyncConfirmationModal = ({ isOpen, onClose, onConfirm }) => {
  if (!isOpen) return null;
  return (
    <div className="absolute inset-0 z-[60] bg-black/80 backdrop-blur-sm flex items-center justify-center p-6 animate-in fade-in duration-200">
      <div className="bg-gray-900 border border-gray-700 w-full max-w-xs rounded-3xl shadow-2xl flex flex-col overflow-hidden animate-in zoom-in-95 duration-300">
        <div className="p-6 text-center">
          <div className="w-12 h-12 bg-blue-900/30 rounded-full flex items-center justify-center mx-auto mb-4"><CalendarCheck className="w-6 h-6 text-blue-400" /></div>
          <h3 className="text-white font-bold text-lg mb-2">同步系统日历</h3>
          <p className="text-gray-400 text-sm leading-relaxed">即将同步您的系统日历，以便在会议开始时智能提醒您开启录音。</p>
        </div>
        <div className="p-4 border-t border-gray-800 bg-gray-900/50 flex gap-3">
          <button onClick={onClose} className="flex-1 py-2.5 bg-gray-800 hover:bg-gray-700 text-gray-300 text-sm font-bold rounded-xl transition-colors">取消</button>
          <button onClick={onConfirm} className="flex-1 py-2.5 bg-blue-600 hover:bg-blue-500 text-white text-sm font-bold rounded-xl transition-colors shadow-lg shadow-blue-900/20">确认同步</button>
        </div>
      </div>
    </div>
  );
};

export const ReminderModal = ({ isOpen, onClose, date, onSave, meetingToEdit }) => {
  const [startTime, setStartTime] = useState('10:00');
  const [endTime, setEndTime] = useState('11:00');
  const [title, setTitle] = useState('会议主题');
  const [isAutoRecord, setIsAutoRecord] = useState(false);
  const [repeatSelection, setRepeatSelection] = useState([]);
  const [isRepeatPickerOpen, setIsRepeatPickerOpen] = useState(false);
  const [isTimePickerOpen, setIsTimePickerOpen] = useState(false);
  const [activeTimeField, setActiveTimeField] = useState('start');
  const [wheelHour, setWheelHour] = useState('10');
  const [wheelMinute, setWheelMinute] = useState('00');

  React.useEffect(() => {
    if (isOpen) {
      if (meetingToEdit) {
        setTitle(meetingToEdit.title || '');
        setStartTime(meetingToEdit.time ? meetingToEdit.time.split('-')[0].trim() : '10:00');
        setEndTime(meetingToEdit.time && meetingToEdit.time.includes('-') ? meetingToEdit.time.split('-')[1].trim() : '11:00');
        setIsAutoRecord(meetingToEdit.autoRecord || false);
        setRepeatSelection(meetingToEdit.repeatDays || []);
      } else {
        setTitle('');
        setStartTime('10:00');
        setEndTime('11:00');
        setIsAutoRecord(false);
        setRepeatSelection([]);
      }
    }
  }, [isOpen, meetingToEdit]);

  const hours = Array.from({ length: 24 }, (_, i) => String(i).padStart(2, '0'));
  const minutes = Array.from({ length: 12 }, (_, i) => String(i * 5).padStart(2, '0')); // 5 分刻度

  const openTimePicker = (field) => {
    setActiveTimeField(field);
    const baseTime = field === 'start' ? startTime : endTime;
    const [h, m] = baseTime.split(':');
    setWheelHour(h || '10');
    setWheelMinute(m || '00');
    setIsTimePickerOpen(true);
  };

  const confirmTime = () => {
    const formatted = `${wheelHour}:${wheelMinute}`;
    if (activeTimeField === 'start') setStartTime(formatted);
    else setEndTime(formatted);
    setIsTimePickerOpen(false);
  };

  const repeatLabel = repeatSelection.length === 0 ? '永不' : repeatSelection.join('、');
  const toggleRepeatDay = (day) => {
    setRepeatSelection((prev) => (prev.includes(day) ? prev.filter((d) => d !== day) : [...prev, day]));
  };

  if (!isOpen) return null;

  const handleSave = () => {
    onSave({
      id: meetingToEdit ? meetingToEdit.id : undefined,
      title: title || "会议主题",
      time: `${startTime} - ${endTime}`,
      repeatDays: repeatSelection,
      autoRecord: isAutoRecord
    });
    onClose();
  };

  return (
    <div className="absolute inset-0 z-50 bg-black/80 backdrop-blur-sm flex items-center justify-center p-4 animate-in fade-in duration-200">
      <div className="bg-gray-900 border border-gray-700 w-full max-w-sm rounded-3xl shadow-2xl flex flex-col overflow-hidden animate-in slide-in-from-bottom-4 duration-300">
        <div className="p-5 border-b border-gray-800 flex justify-between items-center bg-gray-900/50">
          <h3 className="text-white font-bold flex items-center gap-2"><BellPlus className="w-4 h-4 text-blue-400" />{meetingToEdit ? '编辑预约' : '新建录音预约'}</h3>
          <button onClick={onClose} className="p-1 rounded-full hover:bg-gray-800 text-gray-400 transition-colors"><X className="w-5 h-5" /></button>
        </div>
        <div className="p-6 space-y-6">
          <div className="text-xs font-medium text-gray-500 flex items-center justify-center uppercase tracking-wide"><Calendar className="w-3 h-3 mr-1.5" />{date ? date.toLocaleDateString('zh-CN', { year: 'numeric', month: 'long', day: 'numeric', weekday: 'long' }) : '未选择日期'}</div>
          <div><input type="text" value={title} onChange={(e) => setTitle(e.target.value)} className="w-full bg-gray-800 border border-gray-700 rounded-xl px-4 py-3 text-white text-sm focus:outline-none focus:border-blue-500 transition-colors" placeholder="输入会议主题..." /></div>
          <div>
            <label className="block text-xs font-bold text-gray-400 mb-2 uppercase">时间设定</label>
            <div className="flex items-center gap-2">
              <button
                type="button"
                onClick={() => openTimePicker('start')}
                className="flex-1 flex items-center justify-between bg-gray-800 rounded-xl border border-gray-700 px-3 py-3 text-white text-sm font-mono hover:border-gray-600 transition-colors"
              >
                <span className="flex-1 text-center">{startTime}</span>
                <Clock className="w-4 h-4 text-gray-300 ml-2" />
              </button>
              <span className="text-gray-500 font-bold">-</span>
              <button
                type="button"
                onClick={() => openTimePicker('end')}
                className="flex-1 flex items-center justify-between bg-gray-800 rounded-xl border border-gray-700 px-3 py-3 text-white text-sm font-mono hover:border-gray-600 transition-colors"
              >
                <span className="flex-1 text-center">{endTime}</span>
                <Clock className="w-4 h-4 text-gray-300 ml-2" />
              </button>
            </div>
          </div>

          <div className="flex items-center justify-between py-1 cursor-pointer" onClick={() => setIsRepeatPickerOpen(true)}>
            <span className="text-sm text-gray-300 font-medium">重复预约</span>
            <div className="flex items-center text-sm text-gray-400">
              {repeatLabel}
              <ChevronRight className="w-4 h-4 ml-1 text-gray-500" />
            </div>
          </div>

          <div className="pt-4 border-t border-gray-800">
            <div className="flex items-center justify-between mb-2"><span className="text-sm text-gray-300 font-medium">设备自动录音</span><ToggleSwitch checked={isAutoRecord} onChange={setIsAutoRecord} /></div>
            <div className="flex items-center text-blue-500 text-[10px] cursor-pointer hover:text-blue-400 transition-colors">查看支持的设备 <ExternalLink className="w-3 h-3 ml-1" /></div>
          </div>
        </div>
        <div className="p-4 border-t border-gray-800 bg-gray-900/50 flex gap-3">
          <button onClick={onClose} className="flex-1 py-3 bg-gray-800 hover:bg-gray-700 text-gray-300 text-sm font-bold rounded-xl transition-colors">取消</button>
          <button onClick={handleSave} className="flex-1 py-3 bg-blue-600 hover:bg-blue-500 text-white text-sm font-bold rounded-xl transition-colors shadow-lg shadow-blue-900/20">{meetingToEdit ? '保存修改' : '确认预约'}</button>
        </div>
      </div>
      {isRepeatPickerOpen && (
        <div className="absolute inset-0 bg-black/60 flex items-end justify-center">
          <div className="w-full max-w-sm bg-gray-900 border-t border-gray-700 rounded-t-2xl p-5 space-y-4 animate-in slide-in-from-bottom duration-200">
            <div className="flex items-center justify-between">
              <h4 className="text-white font-bold text-sm">选择重复日期</h4>
              <button onClick={() => setIsRepeatPickerOpen(false)} className="p-2 rounded-full hover:bg-gray-800 text-gray-400"><X className="w-5 h-5" /></button>
            </div>
            <div className="grid grid-cols-4 gap-2">
              {['周一', '周二', '周三', '周四', '周五', '周六', '周日'].map((day) => {
                const active = repeatSelection.includes(day);
                return (
                  <button
                    key={day}
                    onClick={() => toggleRepeatDay(day)}
                    className={`py-2 rounded-lg text-sm font-medium border transition-all ${active ? 'bg-blue-600/20 border-blue-400 text-blue-200' : 'bg-gray-800 border-gray-700 text-gray-300 hover:border-gray-600'}`}
                  >
                    {day}
                  </button>
                );
              })}
            </div>
            <div className="flex items-center justify-between text-xs text-gray-500">
              <button onClick={() => setRepeatSelection([])} className="px-3 py-2 rounded-lg bg-gray-800 border border-gray-700 text-gray-300 hover:bg-gray-700">清空</button>
              <button onClick={() => setIsRepeatPickerOpen(false)} className="px-4 py-2 rounded-lg bg-blue-600 text-white hover:bg-blue-500">完成</button>
            </div>
          </div>
        </div>
      )}
      {isTimePickerOpen && (
        <div className="absolute inset-0 bg-black/60 flex items-end justify-center">
          <div className="w-full max-w-sm bg-gray-900 border-t border-gray-700 rounded-t-2xl p-5 space-y-4 animate-in slide-in-from-bottom duration-200">
            <div className="flex items-center justify-between">
              <h4 className="text-white font-bold text-sm">选择时间</h4>
              <button onClick={() => setIsTimePickerOpen(false)} className="p-2 rounded-full hover:bg-gray-800 text-gray-400"><X className="w-5 h-5" /></button>
            </div>
            <div className="space-y-3">
              <div className="text-xs text-gray-500 mb-1">{activeTimeField === 'start' ? '开始时间' : '结束时间'}</div>
              <div className="flex items-center justify-center gap-4">
                <div className="w-20 h-40 overflow-y-auto no-scrollbar bg-gray-800 rounded-xl border border-gray-700">
                  {hours.map((h) => (
                    <button
                      key={h}
                      onClick={() => setWheelHour(h)}
                      className={`w-full py-2 text-lg font-mono transition-colors ${wheelHour === h ? 'bg-blue-600/20 text-white' : 'text-gray-300 hover:bg-gray-700'}`}
                    >
                      {h}
                    </button>
                  ))}
                </div>
                <span className="text-white text-lg font-mono">:</span>
                <div className="w-20 h-40 overflow-y-auto no-scrollbar bg-gray-800 rounded-xl border border-gray-700">
                  {minutes.map((m) => (
                    <button
                      key={m}
                      onClick={() => setWheelMinute(m)}
                      className={`w-full py-2 text-lg font-mono transition-colors ${wheelMinute === m ? 'bg-blue-600/20 text-white' : 'text-gray-300 hover:bg-gray-700'}`}
                    >
                      {m}
                    </button>
                  ))}
                </div>
              </div>
            </div>
            <button
              onClick={confirmTime}
              className="w-full py-3 bg-blue-600 hover:bg-blue-500 text-white rounded-xl font-medium text-sm transition-colors"
            >
              完成
            </button>
          </div>
        </div>
      )}
    </div>
  );
};

export const ShareModal = ({ isOpen, onClose, meeting, onSystemShare }) => {
  const [activeTab, setActiveTab] = useState('dashboard');
  if (!isOpen || !meeting) return null;
  const summaryPoints = meeting.hotspotContent?.points || [
    { type: 'conclusion', text: '核心结论：项目按期推进，无重大风险。' },
    { type: 'support', text: '关键进展：设计稿已定稿，开发进度 40%。' },
    { type: 'concern', text: '待跟进：下周需确认服务器扩容方案。' }
  ];
  return (
    <div className="absolute inset-0 z-50 bg-black/80 backdrop-blur-sm flex items-end justify-center p-0 animate-in fade-in duration-200">
      <div className="bg-gray-900 border border-gray-700 w-full h-[92vh] rounded-t-3xl shadow-2xl flex flex-col overflow-hidden animate-in slide-in-from-bottom duration-300">
        <div className="w-full flex justify-center pt-3 pb-1" onClick={onClose}><div className="w-12 h-1.5 bg-gray-700 rounded-full" /></div>
        <div className="p-4 flex justify-between items-center bg-gray-900 z-10 shrink-0">
          <button onClick={onClose} className="p-1 rounded-full hover:bg-gray-800 text-gray-400 transition-colors"><X className="w-6 h-6" /></button>
          <div className="flex gap-4">
            <button className="text-gray-400 hover:text-white transition-colors"><Download className="w-5 h-5" /></button>
            <button className="text-gray-400 hover:text-white transition-colors"><LinkIcon className="w-5 h-5" /></button>
            <button onClick={onSystemShare} className="text-gray-400 hover:text-white transition-colors"><MoreHorizontal className="w-5 h-5" /></button>
          </div>
        </div>
        <div className="px-6 pt-2 pb-4 shrink-0">
          <div className="bg-gray-800 p-1 rounded-xl flex">
            <button onClick={() => setActiveTab('dashboard')} className={`flex-1 flex items-center justify-center py-2 rounded-lg text-xs font-bold transition-all ${activeTab === 'dashboard' ? 'bg-gray-700 text-white shadow-sm' : 'text-gray-400 hover:text-gray-300'}`}><LayoutDashboard className="w-3.5 h-3.5 mr-1.5" />Memo</button>
            <button onClick={() => setActiveTab('illustration')} className={`flex-1 flex items-center justify-center py-2 rounded-lg text-xs font-bold transition-all ${activeTab === 'illustration' ? 'bg-gray-700 text-white shadow-sm' : 'text-gray-400 hover:text-gray-300'}`}><Palette className="w-3.5 h-3.5 mr-1.5" />Illustration</button>
          </div>
        </div>
        <div className="flex-1 overflow-y-auto px-4 pb-10 no-scrollbar">
          <div className="bg-white text-black rounded-2xl overflow-hidden shadow-lg flex flex-col relative min-h-full">
            <div className="absolute bottom-3 right-3 z-10 opacity-20 pointer-events-none"><div className="text-[10px] font-bold tracking-widest uppercase">Echo AI</div></div>
            {activeTab === 'dashboard' ? (
              <div className="p-6 flex flex-col h-full">
                <div className="mb-6 border-b border-gray-100 pb-6">
                  <div className="flex justify-between items-start mb-2"><span className="bg-black text-white text-[10px] px-3 py-1 rounded-full font-bold uppercase tracking-wider">{meeting.type || '会议'}</span><span className="text-xs font-mono text-gray-500">{meeting.date}</span></div>
                  <h2 className="text-2xl font-bold leading-tight mb-2">{meeting.title}</h2>
                  <div className="text-xs text-gray-500 flex items-center"><Clock className="w-3 h-3 mr-1" /> {meeting.duration} · {meeting.speakers || 2} 人参与</div>
                </div>
                <div className="flex items-center justify-between bg-gray-50 rounded-xl p-4 mb-6"><div className="text-xs font-bold text-gray-500 uppercase">会议质量得分</div><div className="flex items-baseline"><span className="text-3xl font-bold text-blue-600 mr-1">{meeting.qualityScore || 88}</span><span className="text-xs text-gray-400">/ 100</span></div></div>
                <div className="mb-6 grid grid-cols-2 gap-4">
                  <div className="bg-gray-50 p-3 rounded-xl border border-gray-100 flex flex-col items-center">
                    <div className="w-16 h-16 rounded-full bg-[conic-gradient(at_center,_var(--tw-gradient-stops))] from-blue-500 via-purple-500 to-indigo-500 mb-2 relative"><div className="absolute inset-2 bg-gray-50 rounded-full" /></div>
                    <span className="text-[10px] font-bold text-gray-500 uppercase">情绪雷达</span>
                  </div>
                  <div className="bg-gray-50 p-3 rounded-xl border border-gray-100 flex flex-col justify-center">
                    <div className="space-y-1">
                      <div className="h-1.5 w-full bg-gray-200 rounded-full overflow-hidden"><div className="h-full bg-blue-500 w-3/4" /></div>
                      <div className="h-1.5 w-full bg-gray-200 rounded-full overflow-hidden"><div className="h-full bg-purple-500 w-1/2" /></div>
                      <div className="h-1.5 w-full bg-gray-200 rounded-full overflow-hidden"><div className="h-full bg-green-500 w-2/3" /></div>
                    </div>
                    <span className="text-[10px] font-bold text-gray-500 uppercase mt-2 text-center">关键词云</span>
                  </div>
                </div>
                <div className="flex-1 space-y-5 mb-8">
                  <h4 className="text-sm font-bold text-gray-900 uppercase flex items-center"><Sparkles className="w-4 h-4 mr-2 text-blue-500" /> 智能总结</h4>
                  <div className="space-y-3">{summaryPoints.map((point, i) => (<div key={i} className="flex items-start text-sm leading-relaxed text-gray-700"><div className={`w-2 h-2 rounded-full mt-1.5 mr-3 flex-shrink-0 ${point.type === 'conclusion' ? 'bg-green-500' : point.type === 'concern' ? 'bg-red-500' : 'bg-blue-500'}`} />{point.text}</div>))}</div>
                </div>
                <div className="bg-yellow-50 border border-yellow-100 rounded-xl p-4 mb-6">
                  <h4 className="text-xs font-bold text-yellow-800 uppercase mb-3 flex items-center"><ListTodo className="w-4 h-4 mr-2" /> 待办事项</h4>
                  <div className="space-y-2">{[1, 2].map((_, i) => (<div key={i} className="flex items-center"><div className="w-4 h-4 border border-yellow-600 rounded mr-3 opacity-50" /><div className="h-2 bg-yellow-200/50 rounded w-3/4" /></div>))}</div>
                </div>
              </div>
            ) : (
              <div className="relative h-full flex flex-col min-h-full bg-[#fcfbf7] bg-dot-grid p-6">
                <div className="flex justify-between items-start mb-8 relative">
                  <div className="absolute -top-4 -left-4 w-24 h-8 bg-yellow-200/50 -rotate-2 washi-tape" />
                  <div>
                    <h2 className="text-3xl font-serif text-gray-800 italic mb-1">January</h2>
                    <span className="text-xs font-bold text-gray-400 tracking-[0.2em] uppercase">Week 4</span>
                  </div>
                  <div className="flex flex-col items-center">
                    <span className="text-3xl font-bold text-gray-900">27</span>
                    <span className="text-[10px] font-bold text-gray-400 uppercase border-t border-gray-300 pt-1 mt-1">Wednesday</span>
                  </div>
                </div>
                <div className="flex-1 relative">
                  <div className="absolute -right-2 top-10 w-16 h-16 opacity-80 rotate-12">
                    <div className="w-full h-full bg-blue-100 rounded-full flex items-center justify-center border-2 border-blue-200 border-dashed text-blue-400"><BrainCircuit className="w-8 h-8" /></div>
                  </div>
                  <div className="bg-white shadow-sm border border-gray-100 p-4 rotate-1 mb-6 relative">
                    <div className="absolute -top-2 left-1/2 -translate-x-1/2 w-8 h-4 bg-red-200/50 washi-tape" />
                    <h3 className="font-bold text-gray-900 text-lg mb-2 border-b-2 border-gray-100 pb-1">Focus: {meeting.title}</h3>
                    <p className="text-sm text-gray-600 font-serif leading-relaxed">"Productive session today! We finally settled on the 'Dynamic Island' concept for the loading state. Alex was happy with the UX direction."</p>
                  </div>
                  <div className="space-y-4 pl-2">
                    <div className="flex items-start gap-3">
                      <div className="text-2xl font-serif text-gray-300">01</div>
                      <div className="pt-1">
                        <div className="text-xs font-bold text-gray-400 uppercase mb-1">Key Decision</div>
                        <p className="text-sm font-serif text-gray-700">No full-screen loaders. Subtle status bar only.</p>
                      </div>
                    </div>
                    <div className="flex items-start gap-3">
                      <div className="text-2xl font-serif text-gray-300">02</div>
                      <div className="pt-1">
                        <div className="text-xs font-bold text-gray-400 uppercase mb-1">Action Item</div>
                        <p className="text-sm font-serif text-gray-700 underline decoration-yellow-200 decoration-2 underline-offset-2">Sarah to finalize high-fi UI by Friday.</p>
                      </div>
                    </div>
                  </div>
                </div>
                <div className="mt-8 border-t-2 border-dashed border-gray-300 pt-4 flex justify-between items-end">
                  <div className="flex gap-2">
                    <div className="w-4 h-4 rounded-full bg-blue-400" />
                    <div className="w-4 h-4 rounded-full bg-purple-400" />
                    <div className="w-4 h-4 rounded-full bg-yellow-400" />
                  </div>
                  <span className="font-cursive text-gray-400 text-lg rotate-[-5deg]">Hemory Log</span>
                </div>
              </div>
            )}
            <div className="mt-auto p-6 bg-gray-50 border-t border-gray-100 flex justify-between items-center sticky bottom-0 z-20">
              <div>
                <h4 className="font-bold text-xl text-gray-900 tracking-tight">Hemory</h4>
                <p className="text-xs text-gray-500 italic mt-0.5 font-serif">listen to your heart</p>
              </div>
              <div className="w-12 h-12 bg-white border border-gray-200 rounded-lg flex items-center justify-center shadow-sm"><QrCode className="w-8 h-8 text-gray-800" /></div>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
};
