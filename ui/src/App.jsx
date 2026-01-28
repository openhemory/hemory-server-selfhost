import React, { useEffect, useState } from 'react';
import { Sparkles, X, ArrowRight, Loader2, Home as HomeIcon, Layers, Users } from 'lucide-react';
import GlobalStyles from './components/atoms/GlobalStyles';
import ComponentInspector, { Inspect } from './components/atoms/ComponentInspector';
import Sidebar from './components/sections/Sidebar';
import HomeView from './components/sections/HomeView';
import CalendarView from './components/sections/CalendarView';
import TopicView from './components/sections/TopicView';
import TopicDetailView from './components/sections/TopicDetailView';
import PersonaView from './components/sections/PersonaView';
import DetailView from './components/sections/DetailView';
import WatchSyncView from './components/sections/WatchSyncView';
import RecordingCardSettingsView from './components/sections/RecordingCardSettingsView';
import SettingsView from './components/sections/SettingsView';
import AuthView from './components/sections/AuthView';
import AskAIModal from './components/sections/AskAIModal';
import { SystemShareSheet, AnalysisModal, ShareModal } from './components/sections/modals';
import { callGeminiAPI } from './services/gemini';
import { TRANSCRIPT_DATA } from './data/transcript';
import { INITIAL_SUMMARY_DATA } from './data/summary';
import { TOPICS_DATA } from './data/topics';
import { RECENT_RECORDINGS } from './data/recordings';

export default function App() {
  const [currentView, setCurrentView] = useState('home');
  const [lastView, setLastView] = useState('home');
  const [selectedTopic, setSelectedTopic] = useState(null);
  const [processingProgress, setProcessingProgress] = useState(100);
  const [showAskModal, setShowAskModal] = useState(false);
  const [activeSummaryTab, setActiveSummaryTab] = useState('report');
  const [isSidebarOpen, setIsSidebarOpen] = useState(false);
  const [isRecording, setIsRecording] = useState(false);
  const [isShareModalOpen, setIsShareModalOpen] = useState(false);
  const [isSystemShareOpen, setIsSystemShareOpen] = useState(false);
  const [shareTargetMeeting, setShareTargetMeeting] = useState(null);
  const [currentMeeting, setCurrentMeeting] = useState(null);
  const [summaryData, setSummaryData] = useState(INITIAL_SUMMARY_DATA);
  const [isGeneratingSummary, setIsGeneratingSummary] = useState(false);
  const [chatInput, setChatInput] = useState("");
  const [isChatting, setIsChatting] = useState(false);
  const [chatHistory, setChatHistory] = useState([]);
  const [analysisModalOpen, setAnalysisModalOpen] = useState(false);
  const [analysisTitle, setAnalysisTitle] = useState("");
  const [analysisContent, setAnalysisContent] = useState("");
  const [isAnalyzing, setIsAnalyzing] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);

  useEffect(() => {
    let interval;
    if (processingProgress < 100 && !isRecording) {
      interval = setInterval(() => { setProcessingProgress((prev) => (prev < 100 ? prev + 0.5 : 100)); }, 50);
    }
    return () => clearInterval(interval);
  }, [processingProgress, isRecording]);

  const toggleRecording = () => { if (isRecording) { setIsRecording(false); setProcessingProgress(0); } else { setIsRecording(true); } };
  const getTranscriptText = () => { return TRANSCRIPT_DATA.map((t) => `${t.speaker} (${t.time}): ${t.text}`).join('\n'); };
  const handleGenerateSummary = async () => { setIsGeneratingSummary(true); const transcript = getTranscriptText(); const prompt = `Please analyze...`; const result = await callGeminiAPI(prompt, "Output ONLY JSON."); setIsGeneratingSummary(false); if (result) { try { const cleanJson = result.replace(/```json/g, '').replace(/```/g, '').trim(); setSummaryData((prev) => ({ ...prev, ...JSON.parse(cleanJson) })); } catch (e) { console.error("Failed to parse", e); } } };
  const handleAnalyzeTopic = async (topic) => { setAnalysisTitle(`项目深度透视：${topic.title}`); setAnalysisModalOpen(true); setIsAnalyzing(true); const prompt = `分析项目...`; const result = await callGeminiAPI(prompt); setAnalysisContent(result); setIsAnalyzing(false); };
  const handleAnalyzePersona = async (persona) => { setAnalysisTitle(`沟通风格诊断：${persona.name}`); setAnalysisModalOpen(true); setIsAnalyzing(true); const prompt = `分析成员...`; const result = await callGeminiAPI(prompt); setAnalysisContent(result); setIsAnalyzing(false); };
  const handleAskAI = async () => { if (!chatInput.trim()) return; setIsChatting(true); const userMsg = { role: 'user', text: chatInput }; setChatHistory((prev) => [...prev, userMsg]); setChatInput(""); const prompt = `...`; const result = await callGeminiAPI(prompt); setIsChatting(false); if (result) { setChatHistory((prev) => [...prev, { role: 'ai', text: result }]); } };
  const handleShare = (meeting) => { setShareTargetMeeting(meeting); setIsShareModalOpen(true); };
  const handleSystemShare = () => { setIsSystemShareOpen(true); };
  const handleDeleteMeeting = () => { setConfirmDelete(true); };

  const handleMeetingClick = (meeting, sourceView) => {
    setCurrentMeeting(meeting || null);
    setLastView(sourceView);
    setCurrentView('detail');
  };

  const handleOpenWatchFiles = () => {
    setCurrentView('watchFiles');
    setIsSidebarOpen(false);
  };

  const handleOpenCardDevice = () => {
    setCurrentView('cardDevice');
    setIsSidebarOpen(false);
  };

  const handleBackFromWatchFiles = () => {
    setCurrentView('home');
    setIsSidebarOpen(false);
  };

  const handleBackFromCardDevice = () => {
    setCurrentView('home');
    setIsSidebarOpen(false);
  };

  const handleBackFromDetail = () => {
    setCurrentView(lastView);
  };

  const handleTopicClick = (topicTitle) => {
    const topic = TOPICS_DATA.find((t) => t.title === topicTitle);
    if (topic) {
      setSelectedTopic(topic);
      setCurrentView('topicDetail');
    } else {
      setCurrentView('topic');
    }
  };

  const handlePersonaConversationSelect = (conversation) => {
    if (!conversation) return;
    let match = null;
    if (conversation.recordingId) {
      match = RECENT_RECORDINGS.find((rec) => String(rec.id) === String(conversation.recordingId));
    }
    if (!match && conversation.title) {
      const normalized = conversation.title.trim().toLowerCase();
      match = RECENT_RECORDINGS.find((rec) => rec.title && rec.title.trim().toLowerCase() === normalized);
      if (!match) {
        match = RECENT_RECORDINGS.find((rec) => rec.title && rec.title.trim().toLowerCase().includes(normalized));
      }
    }
    if (match) {
      handleMeetingClick(match, 'persona');
    }
  };

  return (
    <>
      <GlobalStyles />
      <div className="bg-black min-h-screen text-gray-100 font-sans selection:bg-blue-500/30 flex justify-center items-center">
        <div className="w-full h-[100vh] md:w-[390px] md:h-[844px] md:rounded-[40px] md:border-[8px] md:border-gray-800 bg-gray-950 overflow-hidden relative shadow-2xl flex flex-col">
          <div className="hidden md:block absolute top-0 left-1/2 transform -translate-x-1/2 w-32 h-7 bg-black rounded-b-2xl z-50 pointer-events-none"></div>
          <Sidebar isOpen={isSidebarOpen} onClose={() => setIsSidebarOpen(false)} onLogout={() => window.location.reload()} onOpenWatchFiles={handleOpenWatchFiles} onOpenCardDevice={handleOpenCardDevice} />
          <div className="flex-1 overflow-hidden relative">
            {currentView === 'home' && <ComponentInspector name="HomeView"><HomeView processingProgress={processingProgress} setCurrentView={setCurrentView} setIsSidebarOpen={setIsSidebarOpen} isRecording={isRecording} toggleRecording={toggleRecording} onShare={handleShare} onTopicClick={handleTopicClick} onMeetingClick={(rec) => handleMeetingClick(rec, 'home')} /></ComponentInspector>}
            {currentView === 'calendar' && <ComponentInspector name="CalendarView"><CalendarView setCurrentView={setCurrentView} onShare={handleShare} onTopicClick={handleTopicClick} onMeetingClick={(rec) => handleMeetingClick(rec, 'calendar')} /></ComponentInspector>}
            {currentView === 'topic' && <ComponentInspector name="TopicView"><TopicView handleAnalyzeTopic={handleAnalyzeTopic} setCurrentView={setCurrentView} setSelectedTopic={setSelectedTopic} /></ComponentInspector>}
            {currentView === 'topicDetail' && selectedTopic && <ComponentInspector name="TopicDetailView"><TopicDetailView topic={selectedTopic} onBack={() => setCurrentView('topic')} onMeetingClick={(rec) => handleMeetingClick(rec, 'topicDetail')} /></ComponentInspector>}
            {currentView === 'persona' && <ComponentInspector name="PersonaView"><PersonaView handleAnalyzePersona={handleAnalyzePersona} onConversationSelect={handlePersonaConversationSelect} /></ComponentInspector>}
            {currentView === 'watchFiles' && <ComponentInspector name="WatchSyncView"><WatchSyncView onBack={handleBackFromWatchFiles} /></ComponentInspector>}
            {currentView === 'cardDevice' && <ComponentInspector name="RecordingCardSettingsView"><RecordingCardSettingsView onBack={handleBackFromCardDevice} /></ComponentInspector>}
            {currentView === 'detail' && (
              <ComponentInspector name="DetailView">
                <DetailView
                  onBack={handleBackFromDetail}
                  activeSummaryTab={activeSummaryTab}
                  setActiveSummaryTab={setActiveSummaryTab}
                  summaryData={summaryData}
                  isGeneratingSummary={isGeneratingSummary}
                  handleGenerateSummary={handleGenerateSummary}
                  meeting={currentMeeting}
                  onShare={handleShare}
                  onDelete={handleDeleteMeeting}
                />
              </ComponentInspector>
            )}
          </div>
          {confirmDelete && (
            <div className="absolute inset-0 z-50 bg-black/70 backdrop-blur-sm flex items-center justify-center px-4">
              <div className="bg-gray-900 border border-gray-700 rounded-2xl p-6 w-full max-w-sm shadow-2xl">
                <h3 className="text-white font-bold text-lg mb-2">确认删除</h3>
                <p className="text-gray-400 text-sm mb-4">删除后将返回首页，当前会话卡片将被移除（模拟）。</p>
                <div className="flex gap-3">
                  <button onClick={() => setConfirmDelete(false)} className="flex-1 py-2 rounded-xl border border-gray-700 text-gray-300 hover:bg-gray-800 transition-colors">取消</button>
                  <button
                    onClick={() => {
                      setConfirmDelete(false);
                      setCurrentMeeting(null);
                      setCurrentView('home');
                    }}
                    className="flex-1 py-2 rounded-xl bg-red-600 hover:bg-red-500 text-white transition-colors"
                  >
                    确认删除
                  </button>
                </div>
              </div>
            </div>
          )}
          <AnalysisModal isOpen={analysisModalOpen} onClose={() => setAnalysisModalOpen(false)} title={analysisTitle} content={analysisContent} isLoading={isAnalyzing} />
          <ShareModal isOpen={isShareModalOpen} onClose={() => setIsShareModalOpen(false)} meeting={shareTargetMeeting} onSystemShare={handleSystemShare} />
          <SystemShareSheet isOpen={isSystemShareOpen} onClose={() => setIsSystemShareOpen(false)} />

          {showAskModal && (
            <div className="absolute inset-0 z-40 bg-black/60 backdrop-blur-sm flex items-end animate-in fade-in duration-200">
              <div className="bg-gray-900 w-full h-3/5 rounded-t-3xl border-t border-gray-700 flex flex-col shadow-2xl animate-in slide-in-from-bottom duration-300">
                <div className="p-4 border-b border-gray-800 flex justify-between items-center"><div className="flex items-center text-blue-400 font-semibold"><Sparkles className="w-4 h-4 mr-2" />Ask Echo AI</div><button onClick={() => setShowAskModal(false)} className="p-1 rounded-full hover:bg-gray-800 text-gray-400"><X className="w-5 h-5" /></button></div>
                <div className="flex-1 overflow-y-auto p-4 space-y-4">{chatHistory.length === 0 && <div className="text-center text-gray-500 mt-10 text-sm"><p>我可以帮您回顾会议、总结主题<br />或分析某人的发言习惯。</p></div>}{chatHistory.map((msg, i) => (<div key={i} className={`flex ${msg.role === 'user' ? 'justify-end' : 'justify-start'}`}><div className={`max-w-[85%] p-3 rounded-2xl text-sm ${msg.role === 'user' ? 'bg-blue-600 text-white rounded-br-none' : 'bg-gray-800 text-gray-200 rounded-bl-none'}`}>{msg.text}</div></div>))}{isChatting && <div className="flex justify-start"><div className="bg-gray-800 p-3 rounded-2xl rounded-bl-none"><Loader2 className="w-4 h-4 animate-spin text-gray-400" /></div></div>}</div>
                <div className="p-4 bg-gray-900 border-t border-gray-800 pb-8"><div className="flex items-center bg-gray-800 rounded-full border border-gray-700 px-4 py-2"><input className="bg-transparent flex-1 text-sm text-white focus:outline-none" placeholder="问点什么..." value={chatInput} onChange={(e) => setChatInput(e.target.value)} onKeyDown={(e) => e.key === 'Enter' && handleAskAI()} /><button onClick={handleAskAI} className="ml-2 p-2 bg-blue-600 rounded-full text-white"><ArrowRight className="w-4 h-4" /></button></div></div>
              </div>
            </div>
          )}
          {currentView !== 'detail' && currentView !== 'topicDetail' && currentView !== 'calendar' && currentView !== 'watchFiles' && currentView !== 'cardDevice' && (
            <div className="absolute bottom-6 left-0 right-0 px-6 flex items-center justify-between z-30 pointer-events-none">
              <div className="flex bg-white/10 backdrop-blur-md border border-white/20 rounded-full p-1 shadow-xl pointer-events-auto">
                <Inspect name="HomeNavButton" inline><button onClick={() => setCurrentView('home')} className={`px-4 py-2.5 rounded-full transition-all flex items-center justify-center ${currentView === 'home' ? 'bg-white/20 text-white shadow-md' : 'text-gray-200 hover:text-white'}`}><HomeIcon className="w-5 h-5" /></button></Inspect>
                <Inspect name="TopicNavButton" inline><button onClick={() => setCurrentView('topic')} className={`px-4 py-2.5 rounded-full transition-all flex items-center justify-center ${currentView === 'topic' || currentView === 'topicDetail' ? 'bg-white/20 text-white shadow-md' : 'text-gray-200 hover:text-white'}`}><Layers className="w-5 h-5" /></button></Inspect>
                <Inspect name="PersonaNavButton" inline><button onClick={() => setCurrentView('persona')} className={`px-4 py-2.5 rounded-full transition-all flex items-center justify-center ${currentView === 'persona' ? 'bg-white/20 text-white shadow-md' : 'text-gray-200 hover:text-white'}`}><Users className="w-5 h-5" /></button></Inspect>
              </div>
              <Inspect name="AskAIButton" inline>
                <button onClick={() => setShowAskModal(true)} className="w-12 h-12 bg-white/90 hover:bg-white text-blue-600 rounded-full flex items-center justify-center shadow-lg shadow-black/20 active:scale-95 transition-all pointer-events-auto">
                  <Sparkles className="w-5 h-5" />
                </button>
              </Inspect>
            </div>
          )}
        </div>
      </div>
    </>
  );
}
