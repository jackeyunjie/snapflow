const connector = 'feishu-public-view';
const trace = message => globalThis.webkit?.messageHandlers?.snapflowTableTrace?.postMessage(message);
const source = new URL(sourceURL);
const shareToken = source.pathname.split('/').filter(Boolean)[3];
if (!shareToken) throw new Error('公开链接缺少 shareToken');

const response = await fetch(`/space/api/bitable/external/view/share/records_and_meta?shareToken=${encodeURIComponent(shareToken)}&removeFmlExtra=true`);
const body = await response.json();
if (body.code !== 0 || !body.data?.snapshot) {
  throw new Error(body.code === 5 ? '公开分享不可用或需要登录' : `读取表格失败：${body.msg || body.code}`);
}
const snapshot = JSON.parse(body.data.snapshot);
trace('metadata');
const entity = snapshot.viewShareEntity;
if (!entity?.recordMap || !entity?.view?.property?.colInfos) throw new Error('页面缺少公开视图数据');
if (snapshot.hasMore === true || entity.hasMore === true) throw new Error('记录尚未全部取得，已停止导出');

const fieldMap = snapshot.fieldMap || {};
const colInfos = entity.view.property.colInfos;
const fieldOrder = Array.isArray(entity.view.property.fields) ? entity.view.property.fields : Object.keys(fieldMap);
const visibleIDs = fieldOrder.filter(id => colInfos[id]?.hidden !== true && fieldMap[id]);
const recordIDs = Object.keys(entity.recordMap);
const declaredCount = Number(entity.recordsNum ?? recordIDs.length);
if (recordIDs.length === 0 || recordIDs.length !== declaredCount) {
  throw new Error(`记录数量不完整：${recordIDs.length}/${declaredCount}`);
}
if (visibleIDs.length === 0) throw new Error('没有可导出的可见列');
const rankMap = entity.rankInfo?.rankMap || {};
recordIDs.sort((a, b) => String(rankMap[a] ?? '').localeCompare(String(rankMap[b] ?? '')));

const columns = visibleIDs.map(id => ({id, name: fieldMap[id].name || id}));
const records = recordIDs.map(id => ({
  id,
  rank: String(rankMap[id] ?? ''),
  values: Object.fromEntries(visibleIDs.map(fieldId => [fieldId, entity.recordMap[id][fieldId]?.value ?? null]))
}));
const valueOf = (recordId, fieldId) => entity.recordMap[recordId][fieldId]?.value ?? null;
const jobs = [];
for (const record of records) {
  for (const fieldId of visibleIDs) {
    const value = valueOf(record.id, fieldId);
    if (!Array.isArray(value)) continue;
    value.forEach((item, itemIndex) => {
      if (!item?.attachmentToken) return;
      jobs.push({
        id: `att-${String(jobs.length + 1).padStart(4, '0')}`,
        recordId: record.id,
        fieldId,
        itemIndex,
        token: item.attachmentToken,
        name: item.name || `attachment-${jobs.length + 1}`,
        mimeType: item.mimeType || 'application/octet-stream'
      });
    });
  }
}

function isDateField(field) {
  if ([5, 1001, 1002].includes(field?.type)) return true;
  return /时间|日期/.test(field?.name || '');
}

function formatDate(seconds) {
  const date = new Date(seconds * 1000);
  if (Number.isNaN(date.getTime())) return String(seconds);
  const pad = value => String(value).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

function displayItem(item, field) {
  if (item == null) return '';
  if (typeof item === 'string' || typeof item === 'number') return String(item);
  if (typeof item === 'boolean') return item ? '是' : '否';
  if (Array.isArray(item)) return item.map(child => displayItem(child, field)).filter(Boolean).join('、');
  if (item.link && /^https?:\/\//i.test(item.link)) return item.link;
  if (item.attachmentToken) return item.name || '';
  if (item.text != null) return displayItem(item.text, field);
  if (item.name != null) return String(item.name);
  if (item.number != null) return String(item.number);
  if (item.value != null) return displayItem(item.value, field);
  return JSON.stringify(item);
}

function displayValue(value, fieldId) {
  if (value == null) return '';
  const field = fieldMap[fieldId];
  if (typeof value === 'number' && isDateField(field) && value > 1000000000 && value < 100000000000) {
    return formatDate(value);
  }
  return displayItem(value, field);
}

function csvCell(value) {
  const text = String(value ?? '');
  const protectedText = /^\s*[=+\-@]/.test(text) ? `'${text}` : text;
  return /[",\r\n]/.test(protectedText) ? `"${protectedText.replaceAll('"', '""')}"` : protectedText;
}

const csvRows = [
  ['#', ...columns.map(column => column.name)],
  ...records.map((record, index) => [
    String(index + 1),
    ...visibleIDs.map(fieldId => displayValue(record.values[fieldId], fieldId))
  ])
];
const csv = csvRows.map(row => row.map(csvCell).join(',')).join('\r\n') + '\r\n';

const decode = value => Uint8Array.from(atob(value), char => char.charCodeAt(0));
function base64(bytes) {
  let binary = '';
  for (let offset = 0; offset < bytes.length; offset += 32768) {
    binary += String.fromCharCode(...bytes.subarray(offset, offset + 32768));
  }
  return btoa(binary);
}

async function downloadAttachment(job) {
  trace(`cdn-start:${job.id}`);
  const extra = JSON.stringify({sharePerm: {
    shareToken,
    fieldId: job.fieldId,
    recordId: job.recordId,
    offset: '',
    offsetNum: null,
    revToken: entity.revToken
  }});
  const cdnResponse = await fetch('/space/api/box/file/cdn_url_v2/', {
    method: 'POST',
    headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({files: [{file_token: job.token, width: 360, height: 360, policy: 'allow_up'}], extra})
  });
  const cdnBody = await cdnResponse.json();
  const file = cdnBody.data?.[0];
  if (cdnBody.code !== 0 || !file?.permitted || String(file.cipher_type) !== '1') {
    throw new Error(`附件地址或加密参数不可用：${job.name}`);
  }
  const encryptedResponse = await fetch(file.url, {credentials: 'omit'});
  if (!encryptedResponse.ok) throw new Error(`附件下载失败：${job.name} (${encryptedResponse.status})`);
  const cipher = await encryptedResponse.arrayBuffer();
  const key = await crypto.subtle.importKey('raw', decode(file.secret), 'AES-GCM', false, ['decrypt']);
  let plain;
  try {
    plain = await crypto.subtle.decrypt({name: 'AES-GCM', iv: decode(file.nonce), tagLength: 128}, key, cipher);
  } catch {
    throw new Error(`附件解密失败：${job.name}`);
  }
  const bytes = new Uint8Array(plain);
  if (bytes.length === 0) throw new Error(`附件为空：${job.name}`);
  trace(`cdn-done:${job.id}`);
  job.objectURL = URL.createObjectURL(new Blob([plain], {type: job.mimeType}));
  return {id: job.id, recordId: job.recordId, fieldId: job.fieldId, name: job.name, mimeType: job.mimeType, data: base64(bytes)};
}

const attachments = new Array(jobs.length);
let cursor = 0;
async function attachmentWorker() {
  while (cursor < jobs.length) {
    const index = cursor++;
    attachments[index] = await downloadAttachment(jobs[index]);
  }
}
trace(`attachments-start:${jobs.length}`);
await Promise.all(Array.from({length: Math.min(4, jobs.length)}, attachmentWorker));
if (attachments.some(item => !item)) throw new Error('部分附件没有完成');
trace('attachments-done');

const originalTitle = document.title || '飞书公开表';
const meta = document.createElement('meta');
meta.setAttribute('charset', 'utf-8');
const style = document.createElement('style');
style.textContent = 'html,body{margin:0;padding:0;background:#f2f5f8;color:#20242a;font:14px/1.55 -apple-system,BlinkMacSystemFont,"PingFang SC","Helvetica Neue",Arial,sans-serif}main{margin:20px;background:#fff;border:1px solid #e2e7ec;border-radius:12px;padding:22px;box-sizing:border-box}h1{font-size:26px;line-height:1.25;margin:0 0 8px}p{margin:0 0 20px;color:#65707d}table{border-collapse:collapse;table-layout:fixed}th,td{border:1px solid #dfe4e9;padding:12px 14px;text-align:left;vertical-align:top;white-space:pre-wrap;overflow-wrap:anywhere}th{background:#f3f6f9;font-weight:600}td.index,th.index{width:42px;color:#87919c;text-align:right}a{color:#1769aa;text-decoration:none;word-break:break-all}figure{margin:0 0 12px}figure:last-child{margin-bottom:0}img{display:block;max-width:140px;max-height:190px;object-fit:contain;border:1px solid #e2e5e8}figcaption{font-size:12px;color:#68727d;overflow-wrap:anywhere;margin-top:6px}';
document.head.replaceChildren(meta, style);
document.body.replaceChildren();
document.title = originalTitle;
const main = document.createElement('main');
const heading = document.createElement('h1');
heading.textContent = originalTitle.replace(/^🎬\s*/, '');
const summary = document.createElement('p');
summary.textContent = `${records.length} 条记录 · ${columns.length} 个可见字段 · ${jobs.length} 张附件 · 按原始行顺序导出`;
main.append(heading, summary);
const table = document.createElement('table');
const thead = document.createElement('thead');
const headerRow = document.createElement('tr');
const indexHeader = document.createElement('th');
indexHeader.textContent = '#';
indexHeader.className = 'index';
headerRow.append(indexHeader);

function columnWidth(fieldId) {
  const values = records.map(record => displayValue(record.values[fieldId], fieldId));
  if (jobs.some(job => job.fieldId === fieldId)) return 190;
  if (values.some(value => /^https?:\/\//i.test(value))) return 300;
  const longest = Math.max(0, ...values.map(value => value.length));
  return longest > 45 ? 320 : longest > 22 ? 230 : 150;
}

for (const column of columns) {
  const th = document.createElement('th');
  th.textContent = column.name;
  th.style.width = `${columnWidth(column.id)}px`;
  headerRow.append(th);
}
thead.append(headerRow);
table.append(thead);
const tbody = document.createElement('tbody');
for (const [recordIndex, record] of records.entries()) {
  const row = document.createElement('tr');
  row.dataset.recordId = record.id;
  const indexCell = document.createElement('td');
  indexCell.className = 'index';
  indexCell.textContent = String(recordIndex + 1);
  row.append(indexCell);
  for (const fieldId of visibleIDs) {
    const cell = document.createElement('td');
    cell.dataset.fieldId = fieldId;
    const raw = record.values[fieldId];
    const attachmentJobs = jobs.filter(job => job.recordId === record.id && job.fieldId === fieldId);
    if (attachmentJobs.length > 0) {
      for (const job of attachmentJobs) {
        const figure = document.createElement('figure');
        const image = document.createElement('img');
        image.src = job.objectURL;
        image.alt = '';
        await image.decode();
        const caption = document.createElement('figcaption');
        caption.textContent = job.name;
        figure.append(image, caption);
        cell.append(figure);
      }
    } else if (Array.isArray(raw) && raw.some(item => item?.link)) {
      raw.forEach((item, index) => {
        if (!item?.link || !/^https?:\/\//i.test(item.link)) return;
        const link = document.createElement('a');
        link.href = item.link;
        link.textContent = item.link;
        link.rel = 'noreferrer noopener';
        cell.append(link);
        if (index < raw.length - 1) cell.append(document.createElement('br'));
      });
    } else {
      cell.textContent = displayValue(raw, fieldId);
    }
    row.append(cell);
  }
  tbody.append(row);
}
table.append(tbody);
main.append(table);
document.body.append(main);
trace('dom-done');
await new Promise(resolve => setTimeout(resolve, 50));
const width = Math.ceil(document.documentElement.scrollWidth);
const height = Math.ceil(document.documentElement.scrollHeight);
if (width <= 0 || height <= 0 || height > 32768 || width * height > 100000000) {
  throw new Error(`整表尺寸超出安全边界：${width}x${height}`);
}
const manifest = {
  schemaVersion: 1,
  connector,
  title: originalTitle,
  sourceURL,
  rowCount: records.length,
  columnCount: columns.length,
  attachmentCount: jobs.length,
  columns,
  records,
  attachments: jobs.map(job => ({id: job.id, recordId: job.recordId, fieldId: job.fieldId, name: job.name, mimeType: job.mimeType}))
};
trace('return');
return {
  title: originalTitle,
  connector,
  schemaVersion: 1,
  rowCount: records.length,
  columnCount: columns.length,
  attachmentCount: jobs.length,
  width,
  height,
  csv,
  json: JSON.stringify(manifest),
  attachments
};
