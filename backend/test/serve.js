// Serves the sync handler on a free port, for tests. With the storage variables
// unset it keeps workspaces in memory. Prints the port once it is listening.
import http from 'node:http';
import handler from '../api/sync.js';

const server = http.createServer(async (req, res) => {
  let raw = '';
  for await (const chunk of req) raw += chunk;
  req.body = raw;
  res.status = (code) => {
    res.statusCode = code;
    return res;
  };
  res.json = (data) => {
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify(data));
  };
  await handler(req, res);
});

server.listen(0, '127.0.0.1', () => console.log(server.address().port));
