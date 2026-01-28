import React, { useState } from 'react';
import { Sparkles, X, ArrowRight, Loader2 } from 'lucide-react';

const AskAIModal = ({ isOpen, onClose, onAskAI }) => {
  const [chatInput, setChatInput] = useState('');
  const [isChatting, setIsChatting] = useState(false);
  const [chatHistory, setChatHistory] = useState([]);

  const handleAskAI = async () => {
    if (!chatInput.trim()) return;
    
    setIsChatting(true);
    const userMsg = { role: 'user', text: chatInput };
    setChatHistory((prev) => [...prev, userMsg]);
    setChatInput('');
    
    try {
      const result = onAskAI ? await onAskAI(chatInput) : null;
      if (result) {
        setChatHistory((prev) => [...prev, { role: 'ai', text: result }]);
      }
    } catch (error) {
      setChatHistory((prev) => [...prev, { role: 'ai', text: '抱歉，处理请求时出错了。' }]);
    } finally {
      setIsChatting(false);
    }
  };

  if (!isOpen) return null;

  return (
    <div className="absolute inset-0 z-40 bg-black/60 backdrop-blur-sm flex items-end animate-in fade-in duration-200">
      <div className="bg-gray-900 w-full h-3/5 rounded-t-3xl border-t border-gray-700 flex flex-col shadow-2xl animate-in slide-in-from-bottom duration-300">
        {/* Header */}
        <div className="p-4 border-b border-gray-800 flex justify-between items-center">
          <div className="flex items-center text-blue-400 font-semibold">
            <Sparkles className="w-4 h-4 mr-2" />
            Ask Echo AI
          </div>
          <button 
            onClick={onClose} 
            className="p-1 rounded-full hover:bg-gray-800 text-gray-400"
          >
            <X className="w-5 h-5" />
          </button>
        </div>
        
        {/* Chat History */}
        <div className="flex-1 overflow-y-auto p-4 space-y-4">
          {chatHistory.length === 0 && (
            <div className="text-center text-gray-500 mt-10 text-sm">
              <p>
                我可以帮您回顾会议、总结主题
                <br />
                或分析某人的发言习惯。
              </p>
            </div>
          )}
          
          {chatHistory.map((msg, i) => (
            <div 
              key={i} 
              className={`flex ${msg.role === 'user' ? 'justify-end' : 'justify-start'}`}
            >
              <div 
                className={`max-w-[85%] p-3 rounded-2xl text-sm ${
                  msg.role === 'user' 
                    ? 'bg-blue-600 text-white rounded-br-none' 
                    : 'bg-gray-800 text-gray-200 rounded-bl-none'
                }`}
              >
                {msg.text}
              </div>
            </div>
          ))}
          
          {isChatting && (
            <div className="flex justify-start">
              <div className="bg-gray-800 p-3 rounded-2xl rounded-bl-none">
                <Loader2 className="w-4 h-4 animate-spin text-gray-400" />
              </div>
            </div>
          )}
        </div>
        
        {/* Input Area */}
        <div className="p-4 bg-gray-900 border-t border-gray-800 pb-8">
          <div className="flex items-center bg-gray-800 rounded-full border border-gray-700 px-4 py-2">
            <input 
              className="bg-transparent flex-1 text-sm text-white focus:outline-none" 
              placeholder="问点什么..." 
              value={chatInput} 
              onChange={(e) => setChatInput(e.target.value)} 
              onKeyDown={(e) => e.key === 'Enter' && handleAskAI()} 
            />
            <button 
              onClick={handleAskAI} 
              className="ml-2 p-2 bg-blue-600 rounded-full text-white hover:bg-blue-500 transition-colors"
            >
              <ArrowRight className="w-4 h-4" />
            </button>
          </div>
        </div>
      </div>
    </div>
  );
};

export default AskAIModal;
