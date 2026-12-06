// 把 BCRoot.plist 里的 bcEmoji 换成 icon（真正的 PNG 图标）
//
// 面板里原来用的是 emoji 字形，缩放后细节糊、也没有配色层次；
// 改成 draw 自绘的 PNG 图标（渐变 + 高光 + 内阴影 + 符号投影）。
//
// 用法: node scripts/fix_root_icons.js
const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '..');
const PLIST = path.join(ROOT, 'preference', 'Resources', 'BCRoot.plist');

const MAP = {
  '⏰': 'bc_time',
  '☀️': 'bc_weather',
  '🔋': 'bc_battery',
  '🌐': 'bc_speed',
  '📶': 'bc_signal',
  '🎨': 'bc_icons',
  '🛡️': 'bc_escape',
  '👆': 'bc_gesture',
  '⚙️': 'bc_utility',
};

let text = fs.readFileSync(PLIST, 'utf8');
let changed = 0;

for (const [emoji, icon] of Object.entries(MAP)) {
  // plist 可能是 CRLF 换行，用正则而不是字面量匹配
  const re = new RegExp(`<key>bcEmoji</key>\\s*<string>${emoji}</string>`, 'g');
  if (!re.test(text)) {
    console.log('  (skip, not found)', emoji);
    continue;
  }
  re.lastIndex = 0;
  text = text.replace(re, `<key>icon</key>\n\t\t<string>${icon}</string>`);
  changed++;
}

fs.writeFileSync(PLIST, text, 'utf8');
console.log('BCRoot.plist: replaced', changed, 'bcEmoji entries with icon entries');

// 复查
const after = fs.readFileSync(PLIST, 'utf8');
const left = (after.match(/bcEmoji/g) || []).length;
const icons = [...after.matchAll(/<key>icon<\/key>\s*<string>([^<]+)<\/string>/g)].map(m => m[1]);
console.log('remaining bcEmoji:', left);
console.log('icon entries   :', icons.join(', '));
