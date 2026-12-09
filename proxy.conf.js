const mockPort = process.env.MOCK_PORT || 3000;

module.exports = {
  '/api': {
    target: `http://localhost:${mockPort}`,
    secure: false,
    changeOrigin: true,
    pathRewrite: { '^/api': '' },
  },
};
