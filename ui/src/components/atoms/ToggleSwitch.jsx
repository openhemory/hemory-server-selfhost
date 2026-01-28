import React from 'react';

const ToggleSwitch = ({ checked, onChange }) => (
  <div
    className={`relative inline-block w-10 h-6 align-middle select-none transition duration-200 ease-in ${checked ? 'bg-blue-600' : 'bg-gray-600'} rounded-full cursor-pointer`}
    onClick={() => onChange(!checked)}
  >
    <div
      className={`absolute left-0.5 top-0.5 bg-white w-5 h-5 rounded-full shadow-md transform transition-transform duration-200 ease-in ${checked ? 'translate-x-4' : 'translate-x-0'}`}
    />
  </div>
);

export default ToggleSwitch;
