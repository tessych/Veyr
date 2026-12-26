'use strict';
const fs = require('node:fs');
const path = require('node:path');
const {createHash,randomUUID} = require('node:crypto');
const exec = require('node:util').promisify(require('node:child_process').execFile);

module.exports = function offline(home, identity) {
    const dir=path.join(home,'offline');
    const file=t=>path.join(dir,createHash('sha256').update(identity(t)).digest('hex')+'.audio');
    function local(t){
        if (!identity(t)) return null;
        const name=file(t);
        try { return fs.lstatSync(name).isFile()?name:null; } catch {return null;}
    }
    async function download(t){
        if(!identity(t))return false;
        await fs.promises.mkdir(dir,{recursive:true,mode:0o700});
        const temp=path.join(dir,randomUUID()+'.pending');
        try{
            await exec('python3',[path.join(__dirname,'pdeath-exec.py'),'yt-dlp',
                '--ignore-config','--no-plugin-dirs','--quiet','--no-progress','--no-playlist',
                '--socket-timeout','12','--retries','1','--fragment-retries','1',
                '--abort-on-unavailable-fragments','--no-part','--no-continue',
                '-f','ba[ext=m4a]/ba','-o',temp,'--',t.url],
                {timeout:240000,killSignal:'SIGKILL'});
            if(!fs.existsSync(temp))return false;
            await fs.promises.chmod(temp,0o600);
            const {stdout}=await exec('ffprobe',['-v','error','-protocol_whitelist','file',
                '-select_streams','a:0','-show_entries','stream=codec_type','-of','csv=p=0',temp],{timeout:10000});
            if(stdout.trim()!=='audio')throw new Error('Нет аудио');
            await fs.promises.rename(temp,file(t));
            return true;
        }finally{await fs.promises.rm(temp,{force:true});}
    }
    async function save(tracks,progress){
        let done=0,skipped=0,total=0;
        for(const t of tracks){
            progress(++total);
            try{
                if(local(t)||await download(t))done++;
                else skipped++;
            }catch{}
        }
        return {done,skipped,errors:tracks.length-done-skipped};
    }
    return {local,save,remove:t=>fs.rmSync(file(t),{force:true})};
};
