export type PersonId = 'person1' | 'person2';
export type TransactionKind = 'income' | 'expense' | 'settlement';
export type IncomeType = 'salary' | 'bonus' | 'other';
export type PaymentSource = 'house' | 'pocket';
export interface Person { id: PersonId; name: string; color: string; avatar: number; updatedAt?: string; }
export interface Category { id: string; name: string; archived?: boolean; updatedAt?: string; }
export interface Transaction {
  id: string; kind: TransactionKind; amountCents: number; date: string; note: string; personId: PersonId;
  categoryId?: string; incomeType?: IncomeType; source?: PaymentSource; exceptional?: boolean; receipt?: string;
  settlementFor?: PersonId; createdAt: string; updatedAt?: string;
}
export interface AuditEntry { id: string; transactionId: string; action: 'created'|'edited'|'deleted'; at: string; before?: Transaction; after?: Transaction; }
export interface AppSettings { darkMode: boolean; pinEnabled: boolean; biometricEnabled: boolean; pin?: string; updatedAt?: string; }
export interface AppStateData { version: 1; people: Person[]; categories: Category[]; transactions: Transaction[]; audit: AuditEntry[]; settings: AppSettings; setupComplete: boolean; }
export const DEFAULT_CATEGORIES: Category[] = ['كهربا','مية','غاز','نت','موبايل','إيجار','أكل','خضار وفاكهة','مواصلات','بنزين','علاج','مدارس ودروس','ملابس','هدايا','ترفيه','صيانة','أطفال','قسط','أخرى'].map((name,i)=>({id:`category-${i+1}`,name}));
export const initialData = (): AppStateData => ({version:1,people:[{id:'person1',name:'',color:'#C4572F',avatar:0},{id:'person2',name:'',color:'#1F6F6B',avatar:1}],categories:DEFAULT_CATEGORIES,transactions:[],audit:[],settings:{darkMode:true,pinEnabled:false,biometricEnabled:false},setupComplete:false});
