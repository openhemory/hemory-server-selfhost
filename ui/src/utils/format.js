export const parseDuration = (str) => {
  if (!str) return 0;
  if (str.includes('h')) {
    const parts = str.split('h');
    const hours = parseInt(parts[0]) || 0;
    const minPart = parts[1] || "";
    const mins = parseInt(minPart.replace('m', '')) || 0;
    return hours * 60 + mins;
  }
  if (str.includes(':')) {
    const parts = str.split(':');
    const mins = parseInt(parts[0]) || 0;
    const secs = parseInt(parts[1]) || 0;
    return mins;
  }
  return 0;
};
