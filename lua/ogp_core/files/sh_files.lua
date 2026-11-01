OGP.Files = OGP.Files or {}
local Files = OGP.Files

local function backupName(path)
    return (string.gsub(path, "%.json$", "_backup.json"))
end

-- Creates every folder of a path under data/ ("a/b/c.json" creates "a" then "a/b").
local function ensureFolders(path)
    local folder = ""
    for part in string.gmatch(string.match(path, "^(.*)/[^/]+$") or "", "[^/]+") do
        folder = folder == "" and part or (folder .. "/" .. part)
        file.CreateDir(folder)
    end
end

local function load(path, format)
    local raw = file.Read(path, "DATA")
    if not raw or raw == "" then return nil end
    local data = util.JSONToTable(raw)
    if type(data) == "table" and data.format == format then return data, raw end
    return nil
end

-- Writes a text file under data/, creating its folders. Returns true if the file exists afterwards.
function Files.WriteText(path, text)
    ensureFolders(path)
    file.Write(path, text)
    return file.Exists(path, "DATA")
end

-- Reads a JSON file under data/ whose "format" field must equal `format`. A missing file returns
-- nil quietly. A damaged one is reported and the last good copy (written by WriteJSON) is used.
function Files.ReadJSON(path, format)
    local data = load(path, format)
    if data then return data end

    if file.Exists(path, "DATA") then
        OGP.Log.Error("%s is damaged, trying the backup", path)
    end
    return (load(backupName(path), format))
end

-- Writes `data` (a table with a "format" field) and keeps the previous good version as a backup.
function Files.WriteJSON(path, data)
    ensureFolders(path)

    local previous, raw = load(path, data.format)
    if previous then file.Write(backupName(path), raw) end

    file.Write(path, util.TableToJSON(data, true))
    return file.Exists(path, "DATA")
end
