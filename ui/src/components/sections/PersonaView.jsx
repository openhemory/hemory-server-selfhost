import React, { useEffect, useRef, useState } from 'react';
import { Fingerprint, Mic, X, Play, Square, Check, RefreshCw, Plus } from 'lucide-react';
import { Inspect } from '../atoms/ComponentInspector';
import { PERSONAS_DATA } from '../../data/personas';

const PersonaView = ({ handleAnalyzePersona, onConversationSelect = () => {} }) => {
  const baseContacts = PERSONAS_DATA.filter((p) => !p.name.includes('我'));
  const [contacts, setContacts] = useState(baseContacts);
  const [showVoiceModal, setShowVoiceModal] = useState(false);
  const [isRecording, setIsRecording] = useState(false);
  const [hasRecorded, setHasRecorded] = useState(false);
  const [waveform, setWaveform] = useState(Array.from({ length: 16 }, () => 20));
  const [isNewContact, setIsNewContact] = useState(false);
  const [newContactName, setNewContactName] = useState('');
  const [selectedPersona, setSelectedPersona] = useState(null);
  const [showPersonaDetail, setShowPersonaDetail] = useState(false);
  const waveTimer = useRef(null);

  const userPersona = PERSONAS_DATA.find((p) => p.name.includes('我')) || {
    name: '我',
    role: 'Owner',
    meetings: 0,
    color: 'bg-blue-500'
  };
  // Heuristic slot/size/radius choices tuned for compact layout; adjusts automatically when contacts are fewer.
  const layerConfigs = [
    { id: 'inner', capacity: 4, radius: 80, size: 64 },
    { id: 'middle', capacity: 6, radius: 150, size: 52 },
    { id: 'outer', capacity: 6, radius: 195, size: 30 }
  ];

  const totalSlots = layerConfigs.reduce((sum, l) => sum + l.capacity, 0);
  const layerOpacityMap = { inner: 1, middle: 1, outer: 1 };
  const ringOpacityMap = { inner: 0.3, middle: 0.2, outer: 0.1 };
  const sortedContacts = [...contacts].sort((a, b) => b.meetings - a.meetings);
  const visibleContacts = sortedContacts.slice(0, totalSlots);
  const overflowCount = Math.max(0, sortedContacts.length - visibleContacts.length);

  const layers = [];
  let cursor = 0;

  layerConfigs.forEach((layer) => {
    const nodes = visibleContacts.slice(cursor, cursor + layer.capacity);
    cursor += nodes.length;
    layers.push({ ...layer, nodes });
  });

  useEffect(() => {
    if (isRecording) {
      waveTimer.current = setInterval(() => {
        setWaveform((prev) => prev.map(() => 10 + Math.random() * 70));
      }, 120);
    } else if (waveTimer.current) {
      clearInterval(waveTimer.current);
      waveTimer.current = null;
      setWaveform((prev) => prev.map(() => 18));
    }
    return () => {
      if (waveTimer.current) clearInterval(waveTimer.current);
    };
  }, [isRecording]);

  const resetRecording = () => {
    setIsRecording(false);
    setHasRecorded(false);
    setWaveform((prev) => prev.map(() => 18));
    setNewContactName('');
    setIsNewContact(false);
  };

  return (
    <div className="relative h-full w-full bg-gray-950 px-4 pt-6 overflow-y-auto no-scrollbar pb-24">
      <div className="mb-6"><h2 className="text-3xl font-bold text-white mb-1">Persona</h2><p className="text-gray-500 text-xs">我的关系图谱</p></div>
      <Inspect name="VoiceprintCard">
        <div className="bg-gray-900/50 border border-gray-800 rounded-3xl p-5 mb-8 flex items-center justify-between relative overflow-hidden">
          <div className="z-10">
            <div className="text-xs text-gray-500 font-bold mb-2">我的声纹 ID</div>
            <div className="flex items-center text-blue-400 font-mono text-lg font-bold"><Fingerprint className="w-5 h-5 mr-2" />USER_8829_XP</div>
          </div>
          <Inspect name="VoiceprintMicButton" inline>
            <button
              onClick={() => { resetRecording(); setShowVoiceModal(true); }}
              className="w-12 h-12 rounded-full bg-gray-800 flex items-center justify-center text-blue-400 hover:bg-blue-600 hover:text-white transition-all z-10"
            >
              <Mic className="w-5 h-5" />
            </button>
          </Inspect>
          <div className="absolute top-0 right-0 w-32 h-32 bg-blue-900/10 rounded-full blur-3xl -mr-10 -mt-10 pointer-events-none" />
        </div>
      </Inspect>

      {showPersonaDetail && selectedPersona && (
        <div className="absolute inset-0 z-40 bg-black/60 backdrop-blur-sm flex items-end" onClick={() => { setShowPersonaDetail(false); setSelectedPersona(null); }}>
          <div
            className="w-full rounded-t-3xl bg-gray-900 border-t border-gray-800 p-5 pb-6 shadow-2xl"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center gap-3 mb-4">
              <div className={`w-12 h-12 rounded-full flex items-center justify-center text-white font-semibold ${selectedPersona.color} shadow-md shadow-black/30`}>
                <span className="text-sm">{selectedPersona.name[0]}</span>
              </div>
              <div className="flex-1 min-w-0">
                <div className="text-white font-semibold truncate">{selectedPersona.name}</div>
                <div className="text-xs text-gray-500 truncate">{selectedPersona.role}</div>
              </div>
              <div className="text-right">
                <div className="text-[10px] text-gray-500">亲密度</div>
                <div className="text-white font-semibold">{selectedPersona.closeness || 0}%</div>
              </div>
            </div>

            <div className="mb-4">
              <div className="h-2 rounded-full bg-gray-800 overflow-hidden">
                <div
                  className="h-full bg-gradient-to-r from-blue-500 via-purple-500 to-pink-500"
                  style={{ width: `${Math.min(100, selectedPersona.closeness || 0)}%` }}
                />
              </div>
            </div>

            <div className="mb-4">
              <div className="text-xs text-gray-400 mb-2">共同话题</div>
              <div className="flex flex-wrap gap-2">
                {(selectedPersona.topics || []).slice(0, 6).map((t, idx) => (
                  <span key={idx} className="px-2 py-1 rounded-full bg-gray-800/80 border border-gray-700 text-[11px] text-gray-200">
                    {t}
                  </span>
                ))}
                {(!selectedPersona.topics || selectedPersona.topics.length === 0) && (
                  <span className="text-[11px] text-gray-500">暂无数据</span>
                )}
              </div>
            </div>

            <div className="mb-5">
              <div className="text-xs text-gray-400 mb-2">共同参与的会话</div>
              <div className="space-y-2">
                {(selectedPersona.conversations || [])
                  .slice()
                  .sort((a, b) => new Date(b.time) - new Date(a.time))
                  .map((c) => (
                    <button
                      key={c.id}
                      onClick={() => {
                        onConversationSelect(c);
                        setShowPersonaDetail(false);
                        setSelectedPersona(null);
                      }}
                      className="w-full text-left px-3 py-2 rounded-xl bg-gray-800/70 border border-gray-800 hover:border-blue-600/50 hover:bg-gray-800 transition-colors"
                    >
                      <div className="text-sm text-white truncate">{c.title}</div>
                      <div className="text-[11px] text-gray-500">{new Date(c.time).toLocaleString()}
                        {c.project && <span className="ml-2 text-[10px] text-blue-300">{c.project}</span>}
                      </div>
                    </button>
                  ))}
                {(!selectedPersona.conversations || selectedPersona.conversations.length === 0) && (
                  <div className="text-[11px] text-gray-500">暂无相关会话</div>
                )}
              </div>
            </div>

            <div className="space-y-2">
              <Inspect name="AnalyzePersonaButton" inline>
                <button
                  onClick={() => handleAnalyzePersona(selectedPersona)}
                  className="w-full py-2.5 rounded-2xl bg-blue-600 hover:bg-blue-500 text-white text-sm font-semibold transition-colors"
                >
                  分析此会话人
                </button>
              </Inspect>
              <Inspect name="AskAIMoreButton" inline>
                <button
                  onClick={() => handleAnalyzePersona(selectedPersona)}
                  className="w-full py-2.5 rounded-2xl bg-gray-800 border border-gray-700 hover:bg-gray-750 text-white text-sm font-semibold transition-colors"
                >
                  向 AI 追问更多
                </button>
              </Inspect>
            </div>
          </div>
        </div>
      )}
      <div className="relative rounded-3xl p-4 min-h-[400px] h-[64vh] max-h-[580px] overflow-hidden mt-[-88px] md:mt-[-108px]">
        <div className="absolute inset-0 pointer-events-none">
          <div className="absolute inset-0 bg-[radial-gradient(circle_at_center,rgba(99,102,241,0.02)_0%,rgba(15,23,42,0.004)_38%,rgba(15,23,42,0)_68%)]" />
          {layerConfigs.map((layer) => {
            const ringOpacity = ringOpacityMap[layer.id] || 0.2;
            return (
              <div
                key={layer.id}
                className="absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2 rounded-full"
                style={{
                  width: layer.radius * 2,
                  height: layer.radius * 2,
                  background: `radial-gradient(circle, rgba(255,255,255,0) 58%, rgba(255,255,255,${ringOpacity}) 70%, rgba(255,255,255,0) 82%)`
                }}
              />
            );
          })}
        </div>

        <div className="absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2 z-20 pointer-events-none">
          <div className="relative">
            {userPersona.avatar ? (
              <div className="w-12 h-12 rounded-full overflow-hidden ring-2 ring-blue-500/30 shadow-md shadow-black/30">
                <img src={userPersona.avatar} alt="me" className="w-full h-full object-cover" />
              </div>
            ) : (
              <div className={`w-12 h-12 rounded-full flex items-center justify-center text-base font-bold text-white ${userPersona.color} shadow-md shadow-black/30 ring-2 ring-blue-500/30`}>{userPersona.name[0]}</div>
            )}
          </div>
        </div>

        {contacts.length === 0 && (
          <div className="absolute inset-0 flex items-center justify-center text-sm text-gray-500">暂无会话人，先去开启一次对话吧</div>
        )}

        {layers.map((layer) => {
          const angleStep = (Math.PI * 2) / layer.capacity;

          return Array.from({ length: layer.capacity }).map((_, slotIdx) => {
            const p = layer.nodes[slotIdx] || null;
            const angle = -Math.PI / 2 + slotIdx * angleStep;
            const x = Math.cos(angle) * layer.radius;
            const y = Math.sin(angle) * layer.radius;

            if (!p) {
              return (
                <div
                  key={`${layer.id}-placeholder-${slotIdx}`}
                  className="absolute left-1/2 top-1/2"
                  style={{ transform: `translate(-50%, -50%) translate(${x}px, ${y}px)` }}
                >
                  <div
                    className="rounded-full border border-gray-500/15 bg-gray-800/10"
                    style={{ width: layer.size, height: layer.size }}
                  />
                </div>
              );
            }

            return (
              <button
                key={`${layer.id}-${p.id}`}
                onClick={() => {
                  setSelectedPersona(p);
                  setShowPersonaDetail(true);
                }}
                className="absolute left-1/2 top-1/2 focus:outline-none"
                style={{ transform: `translate(-50%, -50%) translate(${x}px, ${y}px)` }}
              >
                <div
                  className={`relative rounded-full flex items-center justify-center text-white font-semibold shadow-sm shadow-black/20 ${p.color}`}
                  style={{
                    width: layer.size,
                    height: layer.size,
                    opacity: layerOpacityMap[layer.id] || 1,
                    filter: layer.id === 'middle' ? 'saturate(50%)' : undefined
                  }}
                >
                  <span className="text-xs opacity-70">{p.name[0]}</span>
                  {layer.id === 'inner' && (
                    <div
                      className="absolute left-1/2 -translate-x-1/2 bottom-0 px-1.5 py-[2px] rounded-full bg-black/65 border border-white/10 text-white text-[10px] shadow-sm pointer-events-none truncate text-center"
                      style={{ width: layer.size }}
                    >
                      {p.name}
                    </div>
                  )}
                </div>
              </button>
            );
          });
        })}

        {overflowCount > 0 && (
          <div className="absolute bottom-6 right-6 px-3 py-1.5 rounded-full bg-gray-900/90 border border-gray-800 text-gray-300 text-xs shadow-lg">
            +{overflowCount} 更多
          </div>
        )}
      </div>

      {showVoiceModal && (
        <div className="absolute inset-0 z-40 bg-black/70 backdrop-blur-sm flex items-center justify-center px-4" onClick={() => { setShowVoiceModal(false); resetRecording(); }}>
          <div
            className="w-full max-w-sm bg-gray-900 border border-gray-800 rounded-2xl p-5 shadow-2xl space-y-4"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center justify-between">
              <div>
                <div className="text-xs text-blue-300 uppercase tracking-wide">{isNewContact ? '新增声纹' : '声纹录制'}</div>
                <div className="text-white font-bold text-lg">{isNewContact ? '录制联系人声纹' : '请朗读下方示例'}</div>
              </div>
              <button onClick={() => { setShowVoiceModal(false); resetRecording(); }} className="p-2 rounded-full hover:bg-gray-800 text-gray-400">
                <X className="w-4 h-4" />
              </button>
            </div>

            {isNewContact && (
              <div className="space-y-2">
                <div className="text-xs text-gray-400">联系人姓名</div>
                <input
                  className="w-full bg-gray-800 border border-gray-700 rounded-xl px-3 py-2 text-sm text-white focus:outline-none focus:border-blue-500"
                  placeholder="请输入联系人姓名"
                  value={newContactName}
                  onChange={(e) => setNewContactName(e.target.value)}
                />
              </div>
            )}

            <div className="bg-gray-800/60 border border-gray-700 rounded-xl p-3 text-sm text-gray-200 leading-relaxed">
              “你好，我是 Echo，正在注册我的专属声纹。以下是测试段落，保持自然语速和语调，便于系统识别。”
            </div>

            <div className="bg-gray-900/60 border border-gray-800 rounded-xl p-3">
              <div className="flex items-center justify-between text-xs text-gray-400 mb-2">
                <span>录音波形</span>
                <span className="text-white/80">{isRecording ? '录制中...' : hasRecorded ? '已录制' : '等待开始'}</span>
              </div>
              <div className="h-16 flex items-end gap-[6px]">
                {waveform.map((h, idx) => (
                  <div
                    key={idx}
                    className={`flex-1 rounded-full ${isRecording ? 'bg-blue-400/80' : 'bg-gray-700'}`}
                    style={{ height: `${Math.max(6, Math.min(80, h))}%` }}
                  />
                ))}
              </div>
            </div>

            <div className="flex items-center justify-between gap-2">
              <button
                onClick={resetRecording}
                className="flex-1 px-3 py-2 rounded-xl border border-gray-800 text-gray-300 hover:bg-gray-800 transition-colors flex items-center justify-center gap-2 text-sm"
              >
                <RefreshCw className="w-4 h-4" /> 重置
              </button>
              <button
                onClick={() => {
                  if (isRecording) {
                    setIsRecording(false);
                    setHasRecorded(true);
                  } else {
                    setIsRecording(true);
                    setHasRecorded(false);
                  }
                }}
                className={`flex-1 px-3 py-2 rounded-xl text-white transition-colors flex items-center justify-center gap-2 text-sm ${
                  isRecording ? 'bg-red-600 hover:bg-red-500' : 'bg-blue-600 hover:bg-blue-500'
                }`}
              >
                {isRecording ? <Square className="w-4 h-4" /> : <Play className="w-4 h-4" />}
                {isRecording ? '停止' : '开始录制'}
              </button>
            </div>

            <button
              disabled={isNewContact ? !(hasRecorded && newContactName.trim()) : !hasRecorded}
              className={`w-full px-3 py-2 rounded-xl text-white flex items-center justify-center gap-2 text-sm ${
                isNewContact
                  ? hasRecorded && newContactName.trim()
                    ? 'bg-emerald-600 hover:bg-emerald-500'
                    : 'bg-gray-800 text-gray-500 cursor-not-allowed'
                  : hasRecorded
                    ? 'bg-emerald-600 hover:bg-emerald-500'
                    : 'bg-gray-800 text-gray-500 cursor-not-allowed'
              }`}
              onClick={() => {
                if (isNewContact && hasRecorded && newContactName.trim()) {
                  const newEntry = {
                    id: Date.now(),
                    name: newContactName.trim(),
                    role: '未分类',
                    meetings: 0,
                    voiceId: `v_${Math.floor(Math.random() * 900 + 100)}`,
                    color: 'bg-gray-600',
                    traits: '新添加'
                  };
                  setContacts((prev) => [newEntry, ...prev]);
                }
                setShowVoiceModal(false);
                resetRecording();
              }}
            >
              <Check className="w-4 h-4" /> 保存声纹
            </button>
            <div className="text-[11px] text-gray-500 leading-snug">
              录制贴士：保持安静环境，距离麦克 20-30cm；如噪音过大，可重置后重新录制。
            </div>
          </div>
        </div>
      )}
    </div>
  );
};

export default PersonaView;
