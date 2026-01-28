import React, { useState } from 'react';
import { Loader2 } from 'lucide-react';

const AuthView = ({ onSignIn }) => {
  const [isLoading, setIsLoading] = useState(false);
  const [errorMessage, setErrorMessage] = useState(null);

  const handleSignIn = async () => {
    setIsLoading(true);
    setErrorMessage(null);
    try {
      await new Promise(resolve => setTimeout(resolve, 1500));
      onSignIn && onSignIn();
    } catch (error) {
      setErrorMessage('登录失败，请重试');
    } finally {
      setIsLoading(false);
    }
  };

  return (
    <div className="relative w-full h-full bg-black flex flex-col">
      <div className="flex-1 flex flex-col items-center justify-center px-10">
        <div className="flex flex-col items-center space-y-4 mb-16">
          {/* Logo - Waveform circle with gradient */}
          <div className="w-20 h-20 rounded-full bg-gradient-to-br from-purple-500 to-blue-500 flex items-center justify-center shadow-lg shadow-purple-500/30">
            <svg className="w-12 h-12 text-white" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <circle cx="12" cy="12" r="10" strokeOpacity="0.3" />
              <path d="M8 12v-2m0 4v-2m4-4v8m4-6v4" strokeLinecap="round" />
            </svg>
          </div>
          
          <h1 className="text-3xl font-bold text-white tracking-tight">Hemory</h1>
          <p className="text-gray-500 text-sm">智能音频管理与分析</p>
        </div>

        {/* Sign in with Apple button */}
        <button
          onClick={handleSignIn}
          disabled={isLoading}
          className="w-full max-w-xs h-12 bg-white hover:bg-gray-100 text-black font-semibold rounded-xl flex items-center justify-center space-x-2 transition-all active:scale-[0.98] disabled:opacity-50"
        >
          <svg className="w-5 h-5" viewBox="0 0 24 24" fill="currentColor">
            <path d="M17.05 20.28c-.98.95-2.05.8-3.08.35-1.09-.46-2.09-.48-3.24 0-1.44.62-2.2.44-3.06-.35C2.79 15.25 3.51 7.59 9.05 7.31c1.35.07 2.29.74 3.08.8 1.18-.24 2.31-.93 3.57-.84 1.51.12 2.65.72 3.4 1.8-3.12 1.87-2.38 5.98.48 7.13-.57 1.5-1.31 2.99-2.54 4.09l.01-.01zM12.03 7.25c-.15-2.23 1.66-4.07 3.74-4.25.29 2.58-2.34 4.5-3.74 4.25z"/>
          </svg>
          <span>通过 Apple 登录</span>
        </button>

        {errorMessage && (
          <p className="mt-4 text-red-500 text-xs">{errorMessage}</p>
        )}
      </div>

      {/* Loading overlay */}
      {isLoading && (
        <div className="absolute inset-0 bg-black/50 flex items-center justify-center">
          <Loader2 className="w-8 h-8 text-white animate-spin" />
        </div>
      )}
    </div>
  );
};

export default AuthView;
