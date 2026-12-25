// 功能開關
// 野放：先收起來（2026-12-25）。改成 true 就會恢復：填班可以標野放、名單看得到誰在野放。
// 資料庫裡原本的野放紀錄都留著，收起來的時候畫面上一律當成「沒空」。
export const WILD = false;

// 關掉的時候，把讀回來的資料裡的野放換成沒空（畫面各處就不用各自判斷）
export function hideWild(v) {
  if (WILD || !v || typeof v !== 'object') return v;
  if (Array.isArray(v)) return v.map(hideWild);
  const out = {};
  for (const k in v) {
    if (k === 'mine') out[k] = v[k] && Object.fromEntries(Object.entries(v[k]).filter(([, s]) => s !== 'wild'));
    else if (k === 'availability' && v[k] === 'wild') out[k] = 'none';
    else out[k] = hideWild(v[k]);
  }
  return out;
}
