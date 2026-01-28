import React from 'react';

const TypeBadge = ({ type }) => {
  const styles = {
    Review: 'bg-blue-500/10 text-blue-400 border-blue-500/20',
    Brainstorm: 'bg-purple-500/10 text-purple-400 border-purple-500/20',
    Idea: 'bg-yellow-500/10 text-yellow-400 border-yellow-500/20',
    Scheduled: 'bg-gray-700 text-gray-300 border-gray-600',
  };
  return <span className={`px-2 py-0.5 rounded text-[10px] uppercase font-bold border ${styles[type] || styles.Review}`}>{type === 'Scheduled' ? '待录音' : type}</span>;
};

export default TypeBadge;
