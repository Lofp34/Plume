import {get,put,BlobPreconditionFailedError,BlobNotFoundError} from '@vercel/blob'
import {createHash,timingSafeEqual} from 'node:crypto'
const path='lexique/plume-v1.bin'
const max=1500000
// Le client conserve la clé de chiffrement. Aucun contenu de requête n’est journalisé.
export default async function handler(req,res) {
  res.setHeader('Cache-Control','private, no-store, max-age=0')
  res.setHeader('Vary','Authorization')
  const send=(status,body)=>res.status(status).json(body)
  if (!['GET','PUT'].includes(req.method))return send(405,{error:'method'})
  const verifier=process.env.PLUME_LEXICON_VERIFIER?.trim()
  if(!/^[a-f0-9]{64}$/.test(verifier||'') || !process.env.BLOB_READ_WRITE_TOKEN)return send(503,{error:'configuration'})
  const proof=/^Bearer ([a-f0-9]{64})$/.exec(req.headers.authorization||'')?.[1]
  if(!proof||!timingSafeEqual(Buffer.from(verifier,'hex'),createHash('sha256').update(proof).digest()))return send(401,{error:'access'})
  try {
    if (req.method==='GET') {
      const entry=await get(path,{access:'private',useCache:false})
      if(!entry)return send(200,{version:1,etag:null,box:null})
      if(entry.statusCode!==200 || !entry.blob.etag || entry.blob.size>max) return send(503,{error:'storage'})
      const box=await new Response(entry.stream).text()
      return send(200,{version:1,etag:entry.blob.etag,box})
    }
    if(!/^application\/json(?:;|$)/i.test(req.headers['content-type']||''))return send(415,{error:'type'})
    if(Number(req.headers['content-length'])>max+1024)return send(413,{error:'size'})
    const data=req.body
    const {version,etag,box}=data||{}
    if(version!==1||Object.keys(data).length!==3||typeof box!=='string'||box.length>max||box.length<40 ||
       Buffer.from(box,'base64').toString('base64')!==box ||
       !(etag===null||(typeof etag==='string'&&/^(?:"[a-zA-Z0-9._:-]+"|[a-zA-Z0-9._:-]+)$/.test(etag)&&etag.length<=200)))
      return send(400,{error:'format'})
    const result=await put(path,box,{
      access:'private',addRandomSuffix:false,contentType:'application/octet-stream',
      ...(etag===null ? {allowOverwrite:false} : {allowOverwrite:true,ifMatch:etag})
    })
    return send(200,{version:1,etag:result.etag})
  } catch (error) {
    if(error instanceof BlobNotFoundError && req.method==='GET')return send(200,{version:1,etag:null,box:null})
    if(error instanceof BlobPreconditionFailedError || /already exists|precondition failed|already been uploaded/i.test(error?.message||''))return send(409,{error:'conflict'})
    return send(503,{error:'storage'})
  }
}
