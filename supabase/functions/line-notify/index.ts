// 把通知匣裡還沒送的通知送出去。由排程每分鐘呼叫一次。
// 省訊息額度：會影響出班人數或當事人行程的才走 LINE 推播（清單見 PUSH_KINDS）；確認、婉拒、額滿等進度留在 App 的鈴鐺裡。
import { json, admin, linePush, lineQuota } from '../_shared/util.ts';

const LIFF_URL = `https://liff.line.me/${Deno.env.get('LIFF_ID')}`;
const PUSH_KINDS = new Set((Deno.env.get('LINE_PUSH_KINDS') ?? 'invite,time_change,short_staffed,quota_low,list_exhausted,case_cancelled,cancelled,time_change_declined,direct_added,released,removed,moved,replaced_out,replaced_in').split(','));
const WD = ['日', '一', '二', '三', '四', '五', '六'];

function mdw(day: string) {
  const d = new Date(day + 'T00:00:00Z');
  return `${d.getUTCMonth() + 1}/${d.getUTCDate()}（${WD[d.getUTCDay()]}）`;
}

function row(label: string, value: string, bold = false) {
  return {
    type: 'box', layout: 'baseline', spacing: 'md',
    contents: [
      { type: 'text', text: label, size: 'sm', color: '#6B645D', flex: 2 },
      { type: 'text', text: value, size: 'sm', color: '#1F1D1B', flex: 6, wrap: true, weight: bold ? 'bold' : 'regular' },
    ],
  };
}

function inviteMessage(p: Record<string, any>) {
  return {
    type: 'flex',
    altText: `${p.owner_name} 邀你 ${mdw(p.day)} 出班`,
    contents: {
      type: 'bubble',
      header: {
        type: 'box', layout: 'vertical', backgroundColor: '#C2410C', paddingAll: '16px',
        contents: [{ type: 'text', text: `${p.owner_name} 想邀你出班`, color: '#FFFFFF', weight: 'bold', size: 'md' }],
      },
      body: {
        type: 'box', layout: 'vertical', spacing: 'sm',
        contents: [
          row('日期', mdw(p.day), true),
          row('時間', `${p.start_time}–${p.end_time}`),
          row('區域', p.area),
          row('類型', p.job_type),
          row('時薪', `NT$ ${p.wage}（其他夥伴看不到）`, true),
        ],
      },
      footer: {
        type: 'box', layout: 'vertical', spacing: 'sm',
        contents: [
          { type: 'button', style: 'primary', color: '#C2410C',
            action: { type: 'postback', label: '確認出班', data: `respond:${p.assignment_id}:yes`, displayText: '確認出班' } },
          { type: 'button', style: 'secondary',
            action: { type: 'postback', label: '婉拒', data: `respond:${p.assignment_id}:no`, displayText: '婉拒' } },
          { type: 'button', style: 'link', action: { type: 'uri', label: '打開小火柴', uri: `${LIFF_URL}?tab=shifts` } },
        ],
      },
    },
  };
}

function timeChangeMessage(p: Record<string, any>) {
  return {
    type: 'text',
    text: `${p.owner_name} ${mdw(p.day)} 的時間改成 ${p.start_time}–${p.end_time}（原本 ${p.old_start}–${p.old_end}）。\n可以配合嗎？請到小火柴回覆，不回覆就維持原班：${LIFF_URL}?tab=shifts`,
  };
}

function shortMessage(p: Record<string, any>) {
  const head = p.stage === 'day_before' ? `明天 ${mdw(p.day)}` : mdw(p.day);
  return {
    type: 'text',
    text: `${head}（${p.area}・${p.job_type}）還缺 ${p.missing} 人。\n可以加人，或找鄰家女孩：${LIFF_URL}?tab=cases`,
  };
}

function caseLabel(p: Record<string, any>) {
  return `${p.owner_name} ${mdw(p.day)}（${p.area}・${p.job_type}）`;
}

function quotaMessage(p: Record<string, any>) {
  return {
    type: 'text',
    text: `小火柴這個月的 LINE 通知用了 ${p.used} 則，還剩 ${Math.max(0, p.quota - p.used)} 則（每月 ${p.quota} 則）。用完以後夥伴會收不到 LINE，可以先考慮升級方案。\n${LIFF_URL}`,
  };
}

function scheduleMessage(kind: string, p: Record<string, any>) {
  let text: string;
  let tab = 'shifts';
  switch (kind) {
    case 'cancelled': // 夥伴自己取消：通知火柴
      text = `${p.member_name} 取消了 ${mdw(p.day)}（${p.area}・${p.job_type}）的班，原因：${p.reason === 'unwell' ? '身體不適' : '有更重要的安排'}。有候補的話，系統會照順位找下一位。`;
      tab = 'cases';
      break;
    case 'time_change_declined': // 夥伴無法配合新時間，班已釋出：通知火柴
      text = `${p.member_name} 無法配合 ${mdw(p.day)}（${p.area}・${p.job_type}）的新時間，已退出這天的班。有候補的話，系統會照順位找下一位。`;
      tab = 'cases';
      break;
    case 'list_exhausted': // 候補用完：通知火柴
      text = `${mdw(p.day)}（${p.area}・${p.job_type}）的候補用完了，還差 ${p.missing} 人，請加人或找鄰家女孩。`;
      tab = 'cases';
      break;
    case 'direct_added': // 火柴直接加入：通知夥伴
      text = `${p.owner_name} 把你加進 ${mdw(p.day)} 的班（${p.area}・${p.job_type}）${p.start_time}–${p.end_time}，時薪 NT$ ${p.wage}。不能出班的話，請到「我的班」取消。`;
      break;
    case 'case_cancelled':
      text = `${caseLabel(p)}的案子取消了，這天不用出班。`;
      break;
    case 'released':
      text = `${caseLabel(p)}${p.reason === 'day_removed' ? '這一天取消了' : '減少人手'}，你的班已釋出，這天不用出班。`;
      break;
    case 'removed':
      text = `${caseLabel(p)}的班已調整，你這天不用出班了。`;
      break;
    case 'moved':
      text = `${p.owner_name} 的案子改期了（原本 ${mdw(p.day)}・${p.area}），原本的班已釋出。新日期會另外邀請你確認。`;
      break;
    case 'replaced_out':
      text = `${caseLabel(p)}的班已由 ${p.new_member_name} 代班，你不用出班。`;
      break;
    default:
      text = `你代替 ${p.old_member_name} 出班：${caseLabel(p)}${p.start_time}–${p.end_time}，時薪 NT$ ${p.wage}。`;
  }
  return { type: 'text', text: `${text}\n${LIFF_URL}?tab=${tab}` };
}

Deno.serve(async (req) => {
  const auth = req.headers.get('Authorization') ?? '';
  const cronSecret = Deno.env.get('CRON_SECRET');
  if (!cronSecret || auth !== `Bearer ${cronSecret}`) {
    return json({ error: 'forbidden' }, 403);
  }
  const db = admin();
  const { data: list, error } = await db.rpc('take_unsent_notifications', { p_limit: 100 });
  if (error) return json({ error: error.message }, 500);

  const done: string[] = [];
  const failed: string[] = [];
  let pushed = 0;
  let limitHit = false;
  for (const n of list ?? []) {
    try {
      if (PUSH_KINDS.has(n.kind) && n.line_user_id) {
        const msg = n.kind === 'invite' ? inviteMessage(n.payload)
          : n.kind === 'short_staffed' ? shortMessage(n.payload)
          : n.kind === 'quota_low' ? quotaMessage(n.payload)
          : n.kind === 'time_change' ? timeChangeMessage(n.payload)
          : scheduleMessage(n.kind, n.payload);
        await linePush(n.line_user_id, [msg]);
        pushed += 1;
      }
      done.push(n.id);
    } catch (e) {
      failed.push(n.id);
      if (/monthly limit/i.test(String((e as Error).message))) limitHit = true;
      await db.rpc('mark_notifications_sent', { p_ids: [n.id], p_error: String((e as Error).message).slice(0, 300) });
    }
  }
  if (done.length) await db.rpc('mark_notifications_sent', { p_ids: done });
  // 有發送過，或每小時整點，更新一次額度用量；查不到也不影響通知
  if (pushed || limitHit || new Date().getMinutes() === 0) {
    try {
      const { used, quota } = await lineQuota();
      const { error: qErr } = await db.rpc('save_line_quota', { p_used: used, p_quota: quota, p_failed: limitHit });
      if (qErr) console.error('save_line_quota', qErr.message);
    } catch (e) {
      console.error('line_quota', String((e as Error).message));
    }
  }
  return json({ sent: done.length, failed: failed.length });
});
