/* ---------- state ---------- */
const blank=()=>({fullName:'',department:'',customDepartment:'',year:'',mobile:'',email:'',acts:[],teamName:'',members:[],agree:false});
let F=blank(),E={},busy=false,failed=false,failureText='',success=null,paymentScreenshot=null,paymentPreviewUrl=null,A={q:'',dept:'',year:'',act:'',regs:null},EM=null,opener=null,pwShow=false,navOpen=false,scrollTo=null,paymentOpen=false,participantCheck=null,checkingParticipant=false,participantCheckError='',player2Check=null,checkingPlayer2=false,player2CheckError='';
const $=s=>document.querySelector(s);
const route=()=>location.hash.slice(1)||'home';
const go=r=>{location.hash=r};
function toast(m,t='ok'){const d=document.createElement('div');d.setAttribute('role','status');d.className='card px-4 py-3 text-sm border-l-4 '+(t==='ok'?'border-l-emerald-500':'border-l-red-500');d.textContent=m;$('#toasts').append(d);setTimeout(()=>d.remove(),3500)}
function modal(h){opener=document.activeElement;$('#modal').innerHTML=`<div class="fixed inset-0 z-50 bg-slate-900/40 flex items-end sm:items-center justify-center p-3" data-do="mclose-bg"><div role="dialog" aria-modal="true" class="card w-full max-w-lg max-h-[90vh] overflow-y-auto p-5 bg-white">${h}</div></div>`;const f=$('#modal').querySelector('input,select,button,textarea');f&&f.focus()}
function closeModal(){$('#modal').innerHTML='';if(paymentPreviewUrl){URL.revokeObjectURL(paymentPreviewUrl);paymentPreviewUrl=null}EM=null;opener&&opener.focus&&opener.focus()}
