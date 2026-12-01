module.exports = { net: { fetch: (...a) => fetch(...a) }, app: { getPath: () => process.env.ECHO_TEST_USER_DATA || require('os').tmpdir(), isPackaged: false }, nativeImage: {} };
