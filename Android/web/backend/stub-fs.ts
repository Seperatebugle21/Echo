// The shared podcast module imports node:fs for downloads; Android downloads natively.
const unavailable = () => { throw new Error('Not available on Android'); };
export default { createWriteStream: unavailable, renameSync: unavailable, unlinkSync: unavailable, existsSync: () => false };
