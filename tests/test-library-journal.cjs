'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const {createBackup} = require('../local-audio/library-backup.cjs');
const N = ['library.json','favorites.json'];
const home = process.env.VEYR_TEMPORARY_RECOVERY_TEST_HOME || fs.mkdtempSync(path.join(os.tmpdir(),'veyr-journal-test-'));
function library() {
    return createBackup({home,readStore:(p) => fs.readFileSync(p),syncDirectory:(p) => {
        const fd = fs.openSync(p, fs.constants.O_DIRECTORY);
        try { fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
    }});
}
function put(i, bytes) {
    const temp = path.join(home, 'test-staged-file');
    fs.writeFileSync(temp, bytes);
    fs.renameSync(temp, path.join(home,N[i]));
}
const mode = process.argv[2];
if (mode === 'crash') {
    library().commit({queue:[],playlists:{},sourceName:'',loopMode:'off'}, [], (p,b) => {
        put(0,b);
        process.exit(98);
    });
} else {
    assert.equal(process.env.VEYR_TEMPORARY_RECOVERY_TEST_HOME, undefined);
    try {
        for (const existed of [false,true]) {
            for (const i of [0,1]) {
                const f = path.join(home,N[i]);
                if (existed) fs.writeFileSync(f, 'old '+i);
                else if (fs.existsSync(f)) fs.unlinkSync(f);
            }
            const verify = () => {
                for (const i of [0,1]) {
                    const f = path.join(home,N[i]);
                    if (existed) assert.equal(fs.readFileSync(f,'utf8'), 'old '+i);
                    else assert.equal(fs.existsSync(f),false);
                }
                assert.equal(fs.existsSync(path.join(home,'.restore-pending-v1')),false);
            };
            let calls = 0;
            assert.throws(() => library().commit({}, [], (p,b) => {
                if (++calls===2) throw new Error('simulated second disk-write failure');
                put(0,b);
            }), /simulated/);
            verify();
            const child = spawnSync(process.execPath,[__filename,'crash'],{env:{...process.env,VEYR_TEMPORARY_RECOVERY_TEST_HOME:home}});
            assert.equal(child.status,98,child.stderr?.toString());
            assert.equal(fs.existsSync(path.join(home,'.restore-pending-v1')),true);
            library().recover();
            verify();
        }
        console.log('restore transaction: rollback after write failure + crash recovery with existing/missing originals: PASS');
    } finally { fs.rmSync(home,{recursive:true,force:true}); }
}
