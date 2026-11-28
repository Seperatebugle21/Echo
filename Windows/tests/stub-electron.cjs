module.exports = { net: { fetch: (...a) => fetch(...a) }, app: { getPath: () => require('os').tmpdir(), isPackaged: false }, nativeImage: {} };
