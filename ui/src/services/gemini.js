export const callGeminiAPI = async (prompt, systemInstruction = "") => {
  const apiKey = ""; // 这里需要填入你的 API Key，如果为空则使用模拟数据
  if (!apiKey) {
    return new Promise((resolve) =>
      setTimeout(() => resolve("这是一个模拟的 AI 回复。由于未检测到 API Key，无法调用 Gemini 实时生成内容。"), 1500)
    );
  }
  const url = `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-09-2025:generateContent?key=${apiKey}`;
  const payload = {
    contents: [{ parts: [{ text: prompt }] }],
    systemInstruction: { parts: [{ text: systemInstruction }] }
  };
  try {
    const response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload)
    });
    if (!response.ok) throw new Error(`HTTP error! status: ${response.status}`);
    const data = await response.json();
    return data.candidates?.[0]?.content?.parts?.[0]?.text;
  } catch (error) {
    console.error("Gemini API Error:", error);
    return null;
  }
};
