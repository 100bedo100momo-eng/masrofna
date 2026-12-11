import { AppStateData, PersonId } from './types';
import { isValidISODate } from './money';
export interface BackupFile { app:'مصروفنا'; formatVersion:1; exportedAt:string; data:AppStateData; }
const isRecord=(v:unknown):v is Record<string,any>=>!!v&&typeof v==='object'&&!Array.isArray(v);
const validDate=(v:unknown):v is string=>typeof v==='string'&&(isValidISODate(v)||(!Number.isNaN(Date.parse(v))&&/^\d{4}-\d{2}-\d{2}T/.test(v)));
const validId=(v:unknown):v is PersonId=>v==='person1'||v==='person2';
const validTransaction=(v:unknown):boolean=>{
 if(!isRecord(v)||typeof v.id!=='string'||!v.id||!Number.isSafeInteger(v.amountCents)||v.amountCents<0||!validDate(v.date)||typeof v.note!=='string'||!validId(v.personId))return false;
 if(v.kind==='income')return ['salary','bonus','other'].includes(v.incomeType);
 if(v.kind==='expense')return typeof v.categoryId==='string'&&(v.source==='house'||v.source==='pocket')&&(v.exceptional===undefined||typeof v.exceptional==='boolean')&&(v.receipt===undefined||typeof v.receipt==='string');
 if(v.kind==='settlement')return validId(v.settlementFor);
 return false;
};
export const makeBackup=(data:AppStateData, now=new Date()):string=>JSON.stringify({app:'مصروفنا',formatVersion:1,exportedAt:now.toISOString(),data} satisfies BackupFile,null,2);
export const parseBackup=(raw:string):BackupFile=>{
 let parsed:unknown;try{parsed=JSON.parse(raw);}catch{throw new Error('ملف النسخة مش JSON صالح');}
 if(!isRecord(parsed))throw new Error('ملف النسخة غير صالح');const b=parsed as Partial<BackupFile>;const d=b.data;
 if(b.app!=='مصروفنا'||b.formatVersion!==1||!isRecord(d)||d.version!==1||!Array.isArray(d.transactions)||!Array.isArray(d.categories)||!Array.isArray(d.people)||!Array.isArray(d.audit))throw new Error('الملف مش نسخة مصروفنا متوافقة');
 if(d.people.length!==2||!d.people.every((p:unknown)=>isRecord(p)&&validId(p.id)&&typeof p.name==='string'&&typeof p.color==='string'&&Number.isInteger(p.avatar)&&p.avatar>=0&&p.avatar<=7)||d.people[0].id!=='person1'||d.people[1].id!=='person2')throw new Error('بيانات الشخصين في الملف غير سليمة');
 if(!d.categories.every((c:unknown)=>isRecord(c)&&typeof c.id==='string'&&typeof c.name==='string'&&(c.archived===undefined||typeof c.archived==='boolean')))throw new Error('في فئة غير سليمة جوه الملف');
 if(!d.transactions.every(validTransaction))throw new Error('في بيانات عملية غير سليمة جوه الملف');
 if(!d.audit.every((a:unknown)=>isRecord(a)&&typeof a.id==='string'&&typeof a.transactionId==='string'&&validDate(a.at)&&['created','edited','deleted'].includes(a.action)))throw new Error('سجل التغييرات في الملف غير سليم');
 if(!isRecord(d.settings)||typeof d.settings.darkMode!=='boolean'||typeof d.settings.pinEnabled!=='boolean'||typeof d.settings.biometricEnabled!=='boolean'||typeof d.setupComplete!=='boolean')throw new Error('إعدادات النسخة غير سليمة');
 return b as BackupFile;
};
export const mergeData=(current:AppStateData,incoming:AppStateData):AppStateData=>{const ids=new Set(current.transactions.map(t=>t.id));const catIds=new Set(current.categories.map(c=>c.id));const audits=new Set(current.audit.map(a=>a.id));return {...current,transactions:[...current.transactions,...incoming.transactions.filter(t=>!ids.has(t.id))],categories:[...current.categories,...incoming.categories.filter(c=>!catIds.has(c.id))],audit:[...current.audit,...incoming.audit.filter(a=>!audits.has(a.id))]};};
