// Checks the Craftlist addon without the game:
//   1. every file in the TOC exists and parses as Lua 5.1 (what WoW runs)
//   2. the addon loads and runs against a mocked WoW API (harness.lua)
// usage: npm test   (or: node run.js <addon folder>; default is ../Craftlist)
const fs = require('fs');
const path = require('path');
const luaparse = require('luaparse');
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari');

const addonDir = path.resolve(process.argv[2] || path.join(__dirname, '..', 'Craftlist'));
const harness = path.join(__dirname, 'harness.lua');

const toc = fs.readFileSync(path.join(addonDir, 'Craftlist.toc'), 'utf8');
const files = toc.split(/\r?\n/).map((line) => line.trim()).filter((line) => line && !line.startsWith('#'));

let bad = 0;
for (const file of files) {
  const full = path.join(addonDir, file.replace(/\\/g, path.sep));
  if (!fs.existsSync(full)) {
    console.log('MISSING       ' + file);
    bad++;
    continue;
  }
  try {
    luaparse.parse(fs.readFileSync(full, 'utf8'), { luaVersion: '5.1' });
    console.log('syntax ok     ' + file);
  } catch (error) {
    console.log('SYNTAX ERROR  ' + file + ': ' + error.message);
    bad++;
  }
}
if (bad) process.exit(1);

const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);
lua.lua_pushstring(L, to_luastring(addonDir.replace(/\\/g, '/')));
lua.lua_setglobal(L, to_luastring('ADDON_DIR'));
lua.lua_createtable(L, files.length, 0);
files.forEach((file, i) => {
  lua.lua_pushstring(L, to_luastring(file.replace(/\\/g, '/')));
  lua.lua_rawseti(L, -2, i + 1);
});
lua.lua_setglobal(L, to_luastring('ADDON_FILES'));

if (lauxlib.luaL_dofile(L, to_luastring(harness)) !== lua.LUA_OK) {
  console.log('HARNESS ERROR: ' + to_jsstring(lua.lua_tostring(L, -1)));
  process.exit(1);
}
lua.lua_getglobal(L, to_luastring('FAILURES'));
const failures = lua.lua_tointeger(L, -1);
process.exit(failures === 0 ? 0 : 1);
