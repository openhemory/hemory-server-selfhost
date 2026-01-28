import React, { useState, useEffect, useCallback, createContext, useContext } from 'react';

const InspectorContext = createContext({ enabled: true });

export const InspectorProvider = ({ children, enabled = true }) => (
  <InspectorContext.Provider value={{ enabled }}>
    {children}
  </InspectorContext.Provider>
);

export const useInspector = () => useContext(InspectorContext);

const ComponentInspector = ({ name, children, className = '', inline = false, block = false }) => {
  const [isHovered, setIsHovered] = useState(false);
  const [showCopied, setShowCopied] = useState(false);
  const { enabled } = useInspector();

  const handleCopy = useCallback((e) => {
    if (isHovered && (e.metaKey || e.ctrlKey) && e.key === 'c') {
      e.preventDefault();
      navigator.clipboard.writeText(name).then(() => {
        setShowCopied(true);
        setTimeout(() => setShowCopied(false), 1500);
      });
    }
  }, [isHovered, name]);

  useEffect(() => {
    if (isHovered && enabled) {
      window.addEventListener('keydown', handleCopy);
      return () => window.removeEventListener('keydown', handleCopy);
    }
  }, [isHovered, handleCopy, enabled]);

  if (!enabled) {
    return children;
  }

  let wrapperStyle;
  if (inline) {
    wrapperStyle = { position: 'relative', display: 'inline-block' };
  } else if (block) {
    wrapperStyle = { position: 'relative', display: 'block' };
  } else {
    wrapperStyle = { position: 'relative', width: '100%', height: '100%' };
  }

  return (
    <div 
      className={`group/inspector ${className}`}
      onMouseEnter={() => setIsHovered(true)}
      onMouseLeave={() => setIsHovered(false)}
      style={wrapperStyle}
    >
      {children}
      
      {isHovered && (
        <>
          {/* Highlight border */}
          <div 
            className="absolute inset-0 pointer-events-none border-2 border-blue-500/60 rounded-lg z-[9998]"
            style={{ boxShadow: 'inset 0 0 0 1px rgba(59, 130, 246, 0.3)' }}
          />
          
          {/* Label */}
          <div className="absolute top-1 left-1 z-[9999] pointer-events-none animate-in fade-in duration-100">
            <div className="bg-blue-600 rounded px-2 py-0.5 shadow-lg flex items-center gap-1.5">
              <span className="text-white text-[10px] font-mono font-semibold">{name}</span>
              <span className="text-blue-200 text-[9px] opacity-80">Cmd+C</span>
            </div>
          </div>
        </>
      )}
      
      {showCopied && (
        <div className="absolute top-1 left-1 z-[9999] pointer-events-none animate-in fade-in duration-100">
          <div className="bg-green-600 rounded px-2 py-0.5 shadow-lg">
            <span className="text-white text-[10px] font-semibold">Copied!</span>
          </div>
        </div>
      )}
    </div>
  );
};

export const Inspect = ComponentInspector;

export default ComponentInspector;
