import { create } from 'zustand';
import * as SQLite from 'expo-sqlite';
import { AppStateData, AuditEntry, Category, initialData, PersonId, Transaction } from '../domain/types';
import { mergeData } from '../domain/backup';
const DB='masrofna.db';
let dbPromise:Promise<SQLite.SQLiteDatabase>|null=null;
let writeQueue:Promise<void>=Promise.resolve();
async function db(){if(!dbPromise)dbPromise=SQLite.openDatabaseAsync(DB);return dbPromise;}
function persist(data:AppStateData){const payload=JSON.stringify(data);writeQueue=writeQueue.catch(()=>undefined).then(async()=>{const d=await db();await d.runAsync('INSERT INTO app_state (id, payload) VALUES (1, ?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload',payload);});return writeQueue;}
export async function loadFromDisk():Promise<AppStateData>{const d=await db();await d.execAsync('CREATE TABLE IF NOT EXISTS app_state (id INTEGER PRIMARY KEY NOT NULL, payload TEXT NOT NULL)');await d.execAsync('CREATE TABLE IF NOT EXISTS transactions (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL)');const row=await d.getFirstAsync<{payload:string}>('SELECT payload FROM app_state WHERE id=1');if(!row)return initialData();try{return JSON.parse(row.payload) as AppStateData;}catch{return initialData();}}
export async function replaceDisk(data:AppStateData){await persist(data);}
interface Store extends AppStateData { hydrated:boolean; hydrate:()=>Promise<void>; setPeople:(names:[string,string],avatars:[number,number])=>void; addTransaction:(t:Transaction)=>void; editTransaction:(id:string,patch:Partial<Transaction>)=>void; deleteTransaction:(id:string)=>void; addCategory:(name:string)=>void; archiveCategory:(id:string)=>void; setSettings:(patch:Partial<AppStateData['settings']>)=>void; restore:(data:AppStateData,merge?:boolean)=>void; }
const stamp=()=>new Date().toISOString();
export const useAppStore=create<Store>((set,get)=>({ ...initialData(), hydrated:false,
 hydrate:async()=>{const d=await loadFromDisk();set({...d,hydrated:true});await persist(d);},
 setPeople:(names,avatars)=>{const d=get();const next={...d,people:d.people.map((p,i)=>({...p,name:names[i].trim(),avatar:avatars[i],updatedAt:stamp()})),setupComplete:true};set(next);void persist(next);},
 addTransaction:(t)=>{const d=get();const entry:AuditEntry={id:`audit-${Date.now()}-${Math.random()}`,transactionId:t.id,action:'created',at:stamp(),after:t};const next={...d,transactions:[t,...d.transactions],audit:[entry,...d.audit]};set(next);void persist(next);},
 editTransaction:(id,patch)=>{const d=get();const before=d.transactions.find(t=>t.id===id);if(!before)return;const after={...before,...patch,updatedAt:stamp()};const entry:AuditEntry={id:`audit-${Date.now()}-${Math.random()}`,transactionId:id,action:'edited',at:stamp(),before,after};const next={...d,transactions:d.transactions.map(t=>t.id===id?after:t),audit:[entry,...d.audit]};set(next);void persist(next);},
 deleteTransaction:(id)=>{const d=get();const before=d.transactions.find(t=>t.id===id);if(!before)return;const entry:AuditEntry={id:`audit-${Date.now()}-${Math.random()}`,transactionId:id,action:'deleted',at:stamp(),before};const next={...d,transactions:d.transactions.filter(t=>t.id!==id),audit:[entry,...d.audit]};set(next);void persist(next);},
 addCategory:(name)=>{const d=get();if(!name.trim())return;const c:Category={id:`custom-${Date.now()}`,name:name.trim(),updatedAt:stamp()};const next={...d,categories:[...d.categories,c]};set(next);void persist(next);},
 archiveCategory:(id)=>{const d=get();const next={...d,categories:d.categories.map(c=>c.id===id?{...c,archived:!c.archived,updatedAt:stamp()}:c)};set(next);void persist(next);},
 setSettings:(patch)=>{const d=get();const next={...d,settings:{...d.settings,...patch,updatedAt:stamp()}};set(next);void persist(next);},
 restore:(data,merge=false)=>{const d=get();const restored=merge?mergeData(d,data):data;set({...restored,hydrated:true});void persist(restored);}
}));
