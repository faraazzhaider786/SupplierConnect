class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.name = 'HttpError';
    this.status = status;
  }
}

function sendError(res, error, fallback) {
  if (error instanceof HttpError) {
    return res.status(error.status).json({ error: error.message });
  }
  console.error(`${fallback}`, error.message);
  return res.status(500).json({ error: fallback });
}

module.exports = { HttpError, sendError };
