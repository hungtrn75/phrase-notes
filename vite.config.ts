import {defineConfig,loadEnv} from 'vite';
import tailwindcss from '@tailwindcss/vite';
import {createYouTubeDictation, YouTubeDictationError} from './functions/youtube-dictation.js';
import {reviewWithGemini,generateDialogue,checkGemini,generateShadowAudio,generateIpa,practiceChunks} from './scripts/gemini.js';
export default defineConfig(({mode})=>({plugins:[tailwindcss(),{
 name:'dictation-youtube-local',
 configureServer(server){
  server.middlewares.use('/api/dictation-youtube',async(req,res)=>{
   if(req.url!=='/'&&req.url!==''){res.statusCode=404;res.end();return;}
   res.setHeader('Content-Type','application/json');
   res.setHeader('Cache-Control','no-store');
   if(req.method!=='POST'){res.statusCode=405;res.end(JSON.stringify({error:'Phương thức không được hỗ trợ.'}));return;}
   const controller=new AbortController();
   res.once('close',()=>controller.abort());
   try{
    let body='';
    for await(const chunk of req){
     body+=chunk;
     if(body.length>2048)throw new YouTubeDictationError('Yêu cầu quá lớn.',413);
    }
    let payload:unknown;
    try{payload=JSON.parse(body);}catch{throw new YouTubeDictationError('Yêu cầu không hợp lệ.',400);}
    const result=await createYouTubeDictation(payload,{signal:controller.signal});
    if(!controller.signal.aborted)res.end(JSON.stringify(result));
   }catch(error){
    if(controller.signal.aborted)return;
    res.statusCode=error instanceof YouTubeDictationError?error.status:500;
    res.end(JSON.stringify({error:error instanceof YouTubeDictationError?error.message:'Không thể xử lý dữ liệu từ YouTube.'}));
   }
  });
 }
},{name:'gemini-local',configureServer(server){server.middlewares.use('/api',async(req,res,next)=>{if(req.url!=='/chunk-practice'&&req.url!=='/review'&&req.url!=='/shadowing'&&req.url!=='/gemini-check'&&req.url!=='/shadowing-audio'&&req.url!=='/shadowing-ipa'){next();return;}if(req.method!=='POST'){res.statusCode=405;res.end();return;}try{let body='';const limit=req.url==='/chunk-practice'?1_650_000:200000;for await(const chunk of req){body+=chunk;if(body.length>limit)throw new Error('Yêu cầu quá lớn.');}const key=(typeof req.headers['x-gemini-api-key']==='string'?req.headers['x-gemini-api-key']:undefined)||loadEnv(mode,process.cwd(),'').GEMINI_API_KEY||process.env.GEMINI_API_KEY;const payload=JSON.parse(body);if(req.url==='/shadowing'){res.setHeader('content-type','application/x-ndjson; charset=utf-8');res.setHeader('cache-control','no-cache, no-transform');res.flushHeaders();const send=(message:unknown)=>res.write(JSON.stringify(message)+'\n');try{send({type:'progress',message:'Máy chủ đã nhận yêu cầu. Đang chuẩn bị gửi tới Gemini…'});const result=await generateDialogue(payload,key,message=>send({type:'progress',message}));send({type:'result',result});}catch(e){send({type:'error',message:e instanceof Error?e.message:'Không thể tạo bài.'});}res.end();return;}const result=await (req.url==='/chunk-practice'?practiceChunks(payload,key):req.url==='/gemini-check'?checkGemini(key):req.url==='/shadowing-audio'?generateShadowAudio(payload,key):req.url==='/shadowing-ipa'?generateIpa(payload,key):reviewWithGemini(payload,key));res.setHeader('content-type','application/json');res.end(JSON.stringify(result));}catch(e){res.statusCode=400;res.setHeader('content-type','application/json');res.end(JSON.stringify({error:e instanceof Error?e.message:'Không thể xử lý yêu cầu.'}));}})}}]}));
