-- Runs plugin/MAson.lua outside grandMA3, against a small fake show, and
-- checks what each route answers.  lua5.4 tests/harness.lua
local failures = 0
local function check(name, ok, detail)
  if ok then print('ok   ' .. name) else failures = failures + 1; print('FAIL ' .. name .. (detail and (': ' .. detail) or '')) end
end

-- A fake object: properties shown as grandMA3 shows them, and children.
local Object = {}
Object.__index = function(self, key)
  if Object[key] then return Object[key] end
  local v = rawget(self, '_props')[key:upper()]
  if v ~= nil then return v end
  return rawget(self, '_handles')[key:lower()]
end
Object.__newindex = function(self, key, value) rawget(self, '_props')[key:upper()] = value end
local function obj(class, props, kids, handles)
  local o = setmetatable({ _class = class, _props = props or {}, _kids = kids or {}, _handles = handles or {} }, Object)
  for i, k in ipairs(o._kids) do rawset(k, '_parent', o); rawset(k, '_index', i) end
  return o
end
function Object:GetClass() return rawget(self, '_class') end
function Object:Children() return rawget(self, '_kids') end
function Object:Count() return #rawget(self, '_kids') end
function Object:Index() return rawget(self, '_index') end
function Object:Parent() return rawget(self, '_parent') end
function Object:Get(name) return rawget(self, '_props')[name:upper()] end
-- grandMA3 ignores a value it can't take, without saying so: a fake
-- property with choices takes only those.
function Object:Set(name, value)
  local choices = rawget(self, '_choices')
  if choices and choices[name:upper()] and not choices[name:upper()][value] then return end
  rawget(self, '_props')[name:upper()] = value
end
function Object:PropertyCount() local n = 0; for _ in pairs(rawget(self, '_props')) do n = n + 1 end; return n end
function Object:PropertyName(i)
  local names = {}
  for k in pairs(rawget(self, '_props')) do names[#names + 1] = k end
  table.sort(names); return names[i + 1]
end
function Object:Addr()
  local p = rawget(self, '_parent')
  if not p then return '1' end
  return p:Addr() .. '.' .. rawget(self, '_index')
end
function Object:AddrNative() return self:Addr() end
-- A new child is numbered after the last, as grandMA3 numbers an OSC line
-- or a remote, and takes the choices its list gives.
function Object:Acquire()
  local kids = rawget(self, '_kids')
  local o = obj(rawget(self, '_childClass') or 'Child', { NAME = 'new', NO = #kids + 1 })
  rawset(o, '_choices', rawget(self, '_childChoices'))
  kids[#kids + 1] = o; rawset(o, '_parent', self); rawset(o, '_index', #kids); return o
end
function Object:Delete(i)
  local kids = rawget(self, '_kids')
  table.remove(kids, i)
  for n, k in ipairs(kids) do rawset(k, '_index', n) end
end

-- A pixel bar: one RGB beam used by three geometry references, three channels apart.
local rgb = obj('Beam', { NAME = 'RGB' })
local function ref(n, patch)
  return obj('GeometryReference', { NAME = 'Pixel' .. n, GEOMETRY = "Beam 1 'RGB'", GRIDX = tostring(n - 1), GRIDY = '0', GRIDZ = '0', POSX = '0', POSY = '0', POSZ = '0' },
    { obj('Break', { NAME = 'Break 1 offset', DMXBREAK = '1', DMXPATCH = tostring(patch) }) })
end
local white = obj('Beam', { NAME = 'White' })
local whiteRef = obj('GeometryReference', { NAME = 'White1', GEOMETRY = "Beam 3 'White'", GRIDX = '3', GRIDY = '0', GRIDZ = '0' },
  { obj('Break', { NAME = 'Break 1 offset', DMXBREAK = '1', DMXPATCH = '11' }) })
local body = obj('Geometry', { NAME = 'Body' }, { ref(1, 2), ref(2, 5), ref(3, 8), whiteRef })
local function channel(coarse, attribute, geometry)
  return obj('DMXChannel', { COARSE = tostring(coarse), FINE = 'None', DMXBREAK = '1', GEOMETRY = geometry },
    { obj('LogicalChannel', { ATTRIBUTE = attribute }) })
end
local mode = obj('DMXMode', { NAME = '10ch', NO = 1 }, {
  obj('DMXChannels', {}, {
    channel(1, 'Dimmer', "Geometry 1 'Body'"),
    channel(1, 'ColorRGB_R', "Beam 1 'RGB'"),
    channel(2, 'ColorRGB_G', "Beam 1 'RGB'"),
    channel(3, 'ColorRGB_B', "Beam 1 'RGB'"),
    channel(1, 'Dimmer', "Beam 3 'White'"),
  }),
}, { geometry = body })
mode._handles.dmxchannels = mode._kids[1]
local fixtureType = obj('FixtureType', { NAME = 'Bar 3', NO = 2, MANUFACTURER = 'Test', SHORTNAME = 'Bar' },
  { obj('Geometries', {}, { rgb, body, white }), obj('DMXModes', {}, { mode }) })
fixtureType._handles.dmxmodes = fixtureType._kids[2]
fixtureType._handles.geometries = fixtureType._kids[1]
local fixture = obj('Fixture', { NAME = 'Bar 1', FID = 101, PATCH = '3.010', BREAK1 = '3.010', POSX = '1.500', POSY = '0.000', POSZ = '4.000',
  ROTX = '0.00°', ROTY = '0.00°', ROTZ = '90.00°', GUID = 'AB CD', MODE = '1 10ch' }, {}, { fixturetype = fixtureType, modedirect = mode })
local fixtures = obj('Fixtures', {}, { fixture })
local stage = obj('Stage', { NAME = 'Stage 1' }, { fixtures }, { fixtures = fixtures })
local patch = obj('Patch', {}, { obj('Stages', { NAME = 'Stages' }, { stage }), obj('FixtureTypes', { NAME = 'FixtureTypes' }, { fixtureType }) })
patch._handles.stages = patch._kids[1]
patch._handles.fixturetypes = patch._kids[2]
patch._props.NAME = 'LivePatch'

-- Sequences as grandMA3 has them: OffCue (no number) and CueZero (0) first,
-- then the cues, numbered in thousandths, each with its parts.
local function part(no, name, props)
  local p = { NAME = name, NO = no, CUEINFADE = '0.00', CUEOUTFADE = '0.00', CUEINDELAY = '0.00', CUEOUTDELAY = '0.00', COMMANDDELAY = '0.00', COMMAND = '', NOTE = '' }
  for k, v in pairs(props or {}) do p[k] = v end
  return obj('Part', p)
end
local function cue(no, name, props, parts)
  local c = { NAME = name, NO = no, TRIGTYPE = 'Go', TRIGTIME = '0.00', NOTE = '' }
  for k, v in pairs(props or {}) do c[k] = v end
  return obj('Cue', c, parts or { part(0, name) })
end
local cueOneAndAHalf = cue(1500, 'Chorus', { NOTE = 'big', TRIGTYPE = 'Follow', TRIGTIME = '2.00' }, {
  part(0, 'Chorus', { CUEINFADE = '0.50', CUEOUTFADE = '1.00', COMMAND = 'Macro 3' }),
  part(10, 'Video', { CUEINDELAY = '0.25' }),
})
local running = obj('Sequence', { NAME = 'Song', NO = 7, PRIORITY = 'LTP', TRACKING = 'Yes', WRAPAROUND = 'No', AUTOSTART = 'Yes', AUTOSTOP = 'Yes', RESTARTMODE = 'First Cue' }, {
  obj('Cue', { NAME = 'OffCue' }, { part(0, 'Part 0') }),
  cue(0, 'CueZero'),
  cue(1000, 'Verse'),
  cueOneAndAHalf,
}, { currentcue = cueOneAndAHalf })
rawset(running, '_running', true); rawset(running, '_fader', 80.0)
local stopped = obj('Sequence', { NAME = 'Sequence 12', NO = 12 }, { obj('Cue', { NAME = 'OffCue' }), cue(0, 'CueZero'), cue(1000, 'Cue 1') })
rawset(stopped, '_fader', 100.0)
function Object:IsRunningPlayback() return rawget(self, '_running') or false end
function Object:GetFader() return rawget(self, '_fader') end
function Object:SetFader(options) rawset(self, '_fader', options.value); rawset(self, '_token', options.token) end
-- Its command-line address: `Sequence 7`, or as set (`Page 1.101`).
function Object:ToAddr() return rawget(self, '_toaddr') or (rawget(self, '_class') .. ' ' .. tostring(self.NO)) end
-- Pools hold only what is in them: sequence 12 is the second child.
local sequences = obj('Sequences', { NAME = 'Sequences', NO = 7 }, { running, stopped })
-- Pools as grandMA3 has them, an object or two in each.
local image = obj('UserImage', { NAME = 'Logo', NO = 1, FILENAME = 'logo.png', FILEPATH = 'C:/media/images', FILESIZE = '14kB',
  SOURCE = 'Showfile', ISRESOURCE = 'No', WIDTH = 128, HEIGHT = 128, FILECONTENT = '\137PNG' })
local images = obj('Images', { NAME = 'Images', NO = 3 }, { image })
local videos = obj('Videos', { NAME = 'Videos', NO = 5 }, {
  obj('Video', { NAME = 'Camera', NO = 2, FILENAME = 'CAMERA (Scan Converter)', FILEPATH = '', FILESIZE = '0B', SOURCE = 'NDI', DURATION = 0, NDISOURCE = 'CAMERA' }),
})
local sounds = obj('Sounds', { NAME = 'Sounds', NO = 6 }, {})
-- No Gobos: a show without a pool answers 404 for it.
local mediaPools = obj('MediaPools', { NAME = 'MediaPools', NO = 2 }, { images, videos, sounds }, { images = images, videos = videos, sounds = sounds })
local meshes = obj('Meshes', { NAME = 'Meshes', NO = 7 }, {
  obj('Mesh', { NAME = '[cube_3ds]', NO = 1, FILENAME = 'cube.3ds', FILEPATH = 'gdtf_generic', FILESIZE = '1kB', SOURCE = 'Resource', ISRESOURCE = 'Yes',
    VERTICESCOUNT = 24, TRIANGLECOUNT = 12, DIMENSION = '1.00,1.00,1.00m', BOUNDINGBOX = 'Min:-0.50,-0.50,-0.50 Max:0.50,0.50,0.50' }),
})
local appearance = obj('Appearance', { NAME = 'Orange', NO = 5, COLOR = '1.0000000000,0.5000000000,0.0000000000,1.0000000000',
  IMAGERGBA = 'ff8000ff', BACKRGBA = 'None', IMAGEMODE = 'Bar', IMAGE = image })
local appearancesPool = obj('Appearances', { NAME = 'Appearances', NO = 4 }, { appearance })
local grandMaster = obj('MasterGrand', { NAME = 'Master', NO = 1, NORMEDVALUE = 75 })
rawset(grandMaster, '_toaddr', 'Master 2.1')
local grand = obj('MasterPoolGrand', { NAME = 'Grand', NO = 2 }, { grandMaster })
local mastersPool = obj('Masters', { NAME = 'Masters', NO = 13 }, { grand })

local macro = obj('Macro', { NAME = 'Song start', NO = 3, APPEARANCE = appearance, NOTE = '' }, {
  obj('MacroLine', { NO = 1, COMMAND = 'SetGlobalVariable SONG "A"', WAIT = 'Follow', ENABLED = 'Yes' }),
  obj('MacroLine', { NO = 2, COMMAND = 'Go+ Sequence 7', WAIT = '0.10', ENABLED = 'No' }),
})
local macrosPool = obj('Macros', { NAME = 'Macros', NO = 9 }, { macro })
local groupsPool = obj('Groups', { NAME = 'Groups', NO = 6 }, { obj('Group', { NAME = 'Wash', NO = 161, NOTE = 'all of them',
  -- Its fixtures, as subfixture indexes and grid places; 999 isn't patched.
  SELECTIONDATA = { { sf_index = 1, grid = { x = 0, y = 0, z = 0, inv = 0 } }, { sf_index = 999, grid = { x = 1, y = 0, z = 0, inv = 0 } } } }) })
local colourPresets = obj('Presets', { NAME = 'Color', NO = 4 }, { obj('Preset', { NAME = 'Red', NO = 11 }), obj('Preset', { NAME = 'Blue', NO = 12 }) })
local presetPoolsPool = obj('PresetPools', { NAME = 'PresetPools', NO = 5 }, { colourPresets })
local executor = obj('Executor', { NAME = "Executor 101 : Sequence 7 'Song'", NO = 101, OBJECT = running, KEYPRESS = 'Go+', FADER = 'Master' })
rawset(executor, '_fader', 80.0); rawset(executor, '_toaddr', 'Page 1.101')
local page = obj('Page', { NAME = 'Main', NO = 1 }, { executor })
local pages = obj('Pages', { NAME = 'Pages', NO = 13 }, { page })
local timersPool = obj('Timers', { NAME = 'Timers', NO = 16 }, {
  obj('Timer', { NAME = 'Changeover', NO = 25, TIMERMODE = 'Countdown', ELAPSEDTIME = '0.00', REMAININGTIME = '2:00.00', COUNTDOWNDURATION = '2:00.00' }),
})
-- A timecode: a marker track, then a track driving the running sequence,
-- its events (out of order, as they can be) under a time range and sub-track.
local function event(time, name, cueObject) return obj('CmdEvent', { NAME = name, TOKEN = name, TIME = time, CUEDESTINATION = cueObject }, {}, { cuedestination = cueObject }) end
local track = obj('Track', { NAME = 'Song - Sequence', NO = 1, TARGET = running }, {
  obj('TimeRange', { NAME = 'TimeRange 1' }, {
    obj('CmdSubTrack', { NAME = 'CmdSubTrack 1', NO = 1 }, {
      event(12.5, 'Go+', cueOneAndAHalf), event(0.5, 'Go+', running._kids[3]), event(20, 'Off'),
    }),
  }),
}, { target = running })
local timecode = obj('Timecode', { NAME = 'Song', NO = 5, RAWOFFSETTCSLOT = 16777216 * 10, FRAMEREADOUT = 'S1<30 fps>', CURSOR = '1m2:15' }, {
  obj('TrackGroup', { NAME = 'TRACK', NO = 1 }, { obj('MarkerTrack', { NAME = 'Marker', NO = 0 }, { obj('Marker', { NAME = 'Chorus', START = '30.000000', DURATION = 4.0 }), obj('Marker', { NAME = 'Point', START = '50.000000', DURATION = 4976035000.0 }) }), track }),
})
local timecodesPool = obj('Timecodes', { NAME = 'Timecodes', NO = 15 }, { timecode })

local pool = obj('Pool', { NAME = 'Default', NO = 1 }, { presetPoolsPool, groupsPool, sequences, macrosPool, pages, timecodesPool, timersPool }, {
  sequences = sequences, pages = pages, macros = macrosPool, groups = groupsPool, presetpools = presetPoolsPool,
  timecodes = timecodesPool, timers = timersPool,
})
local dataPools = obj('DataPools', { NAME = 'DataPools', NO = 14 }, { pool })

local showData = obj('ShowData', { NAME = 'ShowData' }, { mediaPools, appearancesPool, meshes, patch, mastersPool, dataPools }, {
  meshes = meshes, livepatch = patch, datapools = dataPools, appearances = appearancesPool, masters = mastersPool, mediapools = mediaPools,
})
-- What System Info reads, as grandMA3 2.5.1.1 onPC gave it: memory in
-- bytes, the patch's counts, the drives (sizes in MB from methods), and the
-- network's stations by kind.
showData._props.MEMORYFOOTPRINT = 501009780
showData._props.MEMORYLIMIT = 10737418240
showData._props.PARAMETERCOUNT = 0
mediaPools._props.MEMORYFOOTPRINT = 115177631
mediaPools._props.MEMORYLIMIT = 314572800
patch._props.COUNTUICHANNELS = 56864
patch._props.COUNTFIXTURES = 658
patch._props.COUNTSUBFIXTURES = 17783
local function drive(no, name, kind, free, total)
  local d = obj('Drive', { NO = no, NAME = name, DRIVETYPE = kind })
  rawset(d, 'GetMBFreeSpace', function() return free end)
  rawset(d, 'GetMBTotalSpace', function() return total end)
  return d
end
local driveCollect = obj('DriveCollect', { NAME = 'DriveCollect' }, {
  drive(1, 'Internal', 'Internal', 971604, 1929375), drive(2, 'Show Stick', 'Removeable', 96887, 119068) })
local temp = obj('Temp', { NAME = 'Temp' }, { driveCollect }, { drivecollect = driveCollect })
local station = obj('NetworkStation', { NAME = 'FOH', IP = '192.168.1.20', VERSIONBIG = '2.5.1.1' })
local backup = obj('NetworkStation', { NAME = 'Backup', IP = 'No Cable', VERSIONBIG = '2.5.1.1' })
local hostTypes = obj('HostTypes', { NAME = 'HostTypes' }, {
  obj('NetworkStations', { NAME = 'Undefined' }), obj('NetworkStations', { NAME = 'Console' }, { station }),
  obj('NetworkStations', { NAME = 'onPC' }, { backup }), obj('NetworkStations', { NAME = 'PU' }),
  obj('NetworkStations', { NAME = 'NetworkNode' }), obj('NetworkStations', { NAME = 'Switch' }) })
local manet = obj('MAnetSocket', { NAME = 'MAnetSocket', HOSTNAME = 'FOH', SESSION = 'Summer Tour', STATUS = 'Master',
  PRIMARYIP = '192.168.1.20', ENABLESFTP = 'Yes', SHOWFILE = 'Summer Tour' }, { hostTypes }, { hosttypes = hostTypes })
local root = obj('Root', { NAME = 'Root' }, { showData }, { showdata = showData, temp = temp, manetsocket = manet })

-- The Network, In & Out, DMX Protocols and Backup menus, as grandMA3 2.3.2
-- onPC has them (made up, in a show of no one's).
manet._props.LOCATION = 'Local'; manet._props.INTERFACE = '2.1'; manet._props.VERSION = '2.3.2.0'
manet._props.MULTICASTBASE = 'Default'; manet._props.MASTERPRIORITY = 'Low'; manet._props.PUPRIORITY = 'Low'
manet._props.SESSIONMANAGER = 'Yes'; manet._props.ENABLENETWORK = 'Yes'; manet._props.ENABLEREMOTES = 'Yes'
manet._props.ENABLEINVITE = 'Yes'; manet._props.ENABLEREMOTEHID = 'No'; manet._props.PLAYBACKDATAMERGE = 'Yes'
rawset(manet, '_choices', { MASTERPRIORITY = { Low = true, Medium = true, High = true, Highest = true } })
local sessions = obj('Sessions', { NAME = 'Sessions' }, { obj('Session', { NAME = 'Summer Tour@Local', NO = 1 }) })
manet._handles.sessions = sessions
station._props.SESSION = 'Summer Tour'; station._props.STATUS = 'Master'; station._props.ENABLED = 'Yes'
local interfaces = obj('Interfaces', { NAME = 'Interfaces' }, {
  obj('Interface', { NAME = 'eth0', MAC = '00:11:22:33:44:55', LINK = 'Yes', DHCP = 'No', GATEWAY = '', DNS = '', SPEEDMBS = 1000 },
    { obj('NetworkIP', { NAME = 'NetworkIP 1', IP = '192.168.1.20', MASK = '255.255.255.0' }) }),
})
root._handles.interfaces = interfaces

local oscLine = obj('OSCData', { NAME = 'Show control', NO = 1, MODE = 'UDP', DESTINATIONIP = '192.168.1.50', PORT = 8000, PREFIX = '',
  RECEIVE = 'No', SEND = 'Yes', RECEIVECOMMAND = 'No', SENDCOMMAND = 'Yes', ECHOINPUT = 'No', ECHOOUTPUT = 'No', FADERRANGE = 100 })
local oscBase = obj('OSCBase', { NAME = 'OSCBase', ENABLEINPUT = 'Yes', ENABLEOUTPUT = 'No', INTERFACE = '2.1', PREFERREDIP = '192.168.1.1/24' }, { oscLine })
rawset(oscBase, '_childClass', 'OSCData')
rawset(oscBase, '_childChoices', { MODE = { UDP = true, TCP = true } })
rawset(oscLine, '_choices', rawget(oscBase, '_childChoices'))
local psn = obj('PSNProtocol', { NAME = 'PSNProtocol', IN = 'No', OUT = 'No', INTERFACE = '0.0', PREFERREDIP = '10.0.0.0/8' })
local mvr = obj('MVRxchange', { NAME = 'MVRxchange', ENABLED = 'No', GROUPNAME = 'Default', INTERFACE = '1.1' })
local dmxRemote = obj('DmxRemote', { NAME = 'House lights', NO = 1, ENABLED = 'Yes', TARGET = grandMaster, FADER = 'Master', KEY = '',
  OUTFROM = 0, OUTTO = 100, TRIGGERON = 'BFFFFF', TRIGGEROFF = '3FFFFF', INFROM = '000000', INTO = 'FFFFFF', ADDRESS = '10.001', RESOLUTION = '8bit' })
local dmxRemotes = obj('DmxRemotes', { NAME = 'DmxRemotes', ENABLED = 'Yes', FEEDBACKINPUT = 'No' }, { dmxRemote })
rawset(dmxRemotes, '_childClass', 'DmxRemote')
local midiRemotes = obj('MIDIRemotes', { NAME = 'MIDIRemotes', ENABLED = 'No', FEEDBACKINPUT = 'No' })
local dcRemotes = obj('DCRemotes', { NAME = 'DCRemotes', ENABLED = 'No', FEEDBACKINPUT = 'No' })
local remotesObject = obj('Remotes', { NAME = 'Remotes' }, { dcRemotes, midiRemotes, dmxRemotes },
  { dcremotes = dcRemotes, midiremotes = midiRemotes, dmxremotes = dmxRemotes })
local globalSettings = obj('GlobalSettings', { NAME = 'GlobalSettings', AUTOSAVEINTERVAL = '15 Minutes', AUTOSAVECOUNTDOWN = 'Autosave in 0:12:00',
  ENUMSHOWFILENAMEWHENDESCRIPTIONCHANGES = 'No', EXPORTCACHEDOBJECTSONSHOWSAVE = 'No' })
rawset(globalSettings, '_choices', { AUTOSAVEINTERVAL = { Off = true, ['5 Minutes'] = true, ['15 Minutes'] = true, ['30 Minutes'] = true } })
local showMetaData = obj('ShowMetaData', { NAME = 'ShowMetaData', DESCRIPTION = '' })
local showSettings = obj('ShowSettings', { NAME = 'ShowSettings' }, { globalSettings, showMetaData },
  { globalsettings = globalSettings, showmetadata = showMetaData })
showData._handles.oscbase = oscBase; showData._handles.psnprotocol = psn; showData._handles.mvrxchange = mvr
showData._handles.remotes = remotesObject; showData._handles.showsettings = showSettings

local artLine = obj('Art-Net-Data', { NAME = 'Art-Net-Data 1', NO = 1, ENABLED = 'Yes', MODE = 'Output Broadcast', LOCALUNIVERSE = 1, AMOUNT = 4,
  NET = 0, ['ART-NETSUB-NET'] = 0, UNIVERSE = 0, ['ART-NETABSOLUTE'] = 0, SUBSCRIBEDNODES = 0, PACKETDELAY = '0.10ms', ENABLERDM = 'No' })
local artData = obj('ArtNetDataCollect', { NAME = 'ArtNetDataCollect' }, { artLine })
rawset(artData, '_childClass', 'Art-Net-Data')
local artNodes = obj('ArtNetNodeCollect', { NAME = 'ArtNetNodeCollect' }, {
  obj('ArtNetNode', { NAME = 'Node 1', NO = 1, IP = '2.0.0.50' }), obj('ArtNetNode', { NAME = 'Node 2', NO = 2, IP = '2.0.0.51' }) })
local artNet = obj('ArtNet', { NAME = 'ArtNet', IN = 'No', OUT = 'Yes', INTERFACE = '2.1', SETUPMODE = 'No', OUTPUTDELAY = 'None',
  PREFERREDIP = '2.0.0.101/8', BROADCASTTHRESHOLD = 'Default(5)', ARTPOLLRATE = 3 }, { artData, artNodes })
local sacn = obj('sACN', { NAME = 'sACN', IN = 'No', OUT = 'No', INTERFACE = '2.1', SETUPMODE = 'No', OUTPUTDELAY = 'None', DATAVALID = 'Yes' },
  { obj('sACNDataCollect', { NAME = 'sACNDataCollect' }), obj('sACNDiscoveryCollect', { NAME = 'sACNDiscoveryCollect' }) })
local dmxProtocolsObject = obj('DMXProtocols', { NAME = 'DMXProtocols' }, { artNet, sacn }, { artnet = artNet, sacn = sacn })
root._handles.deviceconfigurations = obj('DeviceConfigurations', { NAME = 'DeviceConfigurations' }, { dmxProtocolsObject }, { dmxprotocols = dmxProtocolsObject })

-- Show files: what DirList gives (times on the console's own clock), and
-- what the file system holds.
local files = { ['/shows/Showfiles/Summer Tour.show'] = true, ['/shows/Showfiles/Winter Tour.show'] = true }
function DirList(path)
  local list = {}
  for file in pairs(files) do
    local folder, name = file:match('^(.*)/([^/]+)$')
    if folder == path then list[#list + 1] = { name = name, size = 2048, time = 1797094822 } end
  end
  return list
end
function FileExists(path) return files[path] == true end
function GetPathOverrideFor(kind, base) return (base == '' and '/shows' or base) .. '/' .. kind end
os.remove = function(path) if not files[path] then return nil, 'no such file' end files[path] = nil; return true end
function ObjectList(address) if address == 'Sequence 7' then return { running } end return {} end
local indirect = {}
function CmdIndirect(command) indirect[#indirect + 1] = command end
driveCollect._kids[2]._props.PATH = '/Volumes/SHOW'

-- grandMA3's globals, as far as the plugin uses them.
Enums = { Roles = { Display = 1 }, PathType = { Library = 1, Showfiles = 'Showfiles', Backupfiles = 'Backupfiles', DemoShowfiles = 'DemoShowfiles', TemplateShowfiles = 'TemplateShowfiles' } }
-- As onPC on Windows answers; a console says Console and its model.
HOST = { type = 'onPC', model = 'Undefined', os = 'Windows', root = 'C:/ProgramData/MALightingTechnology' }
function HostType() return HOST.type end
function HostSubType() return HOST.model end
function HostOS() return HOST.os end
function HostRevision() return 'Rev1' end
function SerialNumber() return 'AB12CD34EF56GH78IJ90' end
function ReleaseType() return 'Release' end
function BuildDetails()
  return { BigVersion = '2.5.1.1', CodeType = 'Release', CompileDate = 'Oct  6 2026', CompileTime = '17:36:13',
    GitHash = '0123456789abcdef0123456789abcdef01234567', GitDate = '2026-10-06 09:55:15 +0200', HostType = HOST.type }
end
function SelectedDrive() return driveCollect._kids[1] end
function GetPath(kind) if kind == Enums.PathType.Library then return HOST.root .. '/gma3_library' end end
function Root() return root end
function ShowData() return showData end
function Patch() return patch end
function DataPool() return pool end
function SelectedSequence() return running end
function CurrentExecPage() return page end
function SelectedTimecode() return timecode end
function GetSubfixture(index) if index == 1 then return fixture end end
function Version() return '2.5.1.0' end
function FromAddr(text)
  local o = root
  local first = true
  for n in text:gmatch('%d+') do
    if first then first = false else o = o:Children()[tonumber(n)]; if not o then return nil end end
  end
  return o
end
local vars = {}
function GlobalVars() return vars end
function GetVar(store, name) return store[name] end
function SetVar(store, name, value) store[name] = value end
function Printf() end
function Echo() end
function ErrPrintf() end
local commands = {}
-- grandMA3 2.5.1.1 answers OK.
function Cmd(command) commands[#commands + 1] = command; return 'OK' end

MAsonTest = {}
local Main = assert(loadfile(arg[1] or 'plugin/MAson.lua'))('MAson', nil, nil, nil)
local T = MAsonTest
local function json(v) return T.encode(v) end
T.state.allowed = { read = true, create = false, update = false, delete = false, playback = false }

local status, body = T.answer('GET', '/api/v1/info')
for _, path in ipairs({ '/', '/api/v1', '/api/v1/' }) do
  local s, b = T.answer('GET', path)
  check('GET ' .. path .. ' says where the docs are', s == 200 and b.name == 'MAson' and b.docs:match('^https://') and b.info == '/api/v1/info', json(b))
end
check('info answers', status == 200 and body.name == 'MAson' and body.api == 1, json(body))
check('info says what is allowed', body.allowed.read == true and body.allowed.delete == false and body.allowed.playback == false)
T.state.allowed.read = false
status, body = T.answer('GET', '/api/v1/patch')
check('reading is always allowed, whatever was saved', status == 200, json(body))
T.state.allowed.read = true

status, body = T.answer('GET', '/api/v1/patch')
local f = body.fixtures and body.fixtures[1]
check('patch lists the fixture', status == 200 and f and f.fid == 101 and f.name == 'Bar 1', json(body))
check('patch reads the address', f and f.patch.universe == 3 and f.patch.address == 10)
check('patch reads position and rotation', f and f.position[1] == 1.5 and f.position[3] == 4 and f.rotation[3] == 90)
check('patch names the type and mode', f and f.fixtureType.name == 'Bar 3' and f.mode.name == '10ch' and f.mode.no == 1)

status, body = T.answer('GET', '/api/v1/fixturetypes/2/modes/1/pixels')
check('pixels answers', status == 200 and #body.pixels == 3, json(body))
local p = body.pixels or {}
check('pixel channels follow the break offsets', p[1] and p[1].r == 2 and p[1].g == 3 and p[1].b == 4 and p[3].r == 8 and p[3].b == 10, json(p))
check('pixels carry their grid', p[2] and p[2].grid[1] == 1)
check('pixels footprint takes in every referenced geometry', body.footprint == 11, tostring(body.footprint))

status, body = T.answer('GET', '/api/v1/fixturetypes/9/modes/1/pixels')
check('an unknown fixture type is 404', status == 404)

status, body = T.answer('GET', '/api/v1/object?path=Patch.FixtureTypes.1&depth=1')
check('object by path', status == 200 and body.name == 'Bar 3' and #body.children == 2, json(body))
local where = body.addr
status, body = T.answer('GET', '/api/v1/object?addr=' .. where .. '&depth=0&props=0')
check('object by addr', status == 200 and body.name == 'Bar 3' and body.properties == nil and body.children == nil, json(body))
status, body = T.answer('GET', '/api/v1/object?path=Patch.Nothing')
check('a path to nothing is 404', status == 404)

status, body = T.answer('PATCH', '/api/v1/object?path=Patch.FixtureTypes.1', '{"properties":{"Name":"Renamed"}}')
check('updating is refused until allowed', status == 403, json(body))
T.state.allowed.update = true
status, body = T.answer('PATCH', '/api/v1/object?path=Patch.FixtureTypes.1', '{"properties":{"Name":"Renamed"}}')
check('updating once allowed', status == 200 and fixtureType._props.NAME == 'Renamed', json(body))
check('it says what changed, as a list', json(body.changed) == '["Name"]', json(body.changed))
status, body = T.answer('PATCH', '/api/v1/object?path=Patch.FixtureTypes.1', '{"properties":')
check('bad JSON is 400', status == 400, json(body))

status, body = T.answer('POST', '/api/v1/command', '{"command":"Go+"}')
check('a command needs everything allowed', status == 403)
T.state.allowed.create = true; T.state.allowed.delete = true
status, body = T.answer('POST', '/api/v1/command', '{"command":"Go+ \\"x\\""}')
check('a command once allowed', status == 200 and commands[#commands] == 'Go+ "x"', json(body))

status, body = T.answer('POST', '/api/v1/object/children?path=Patch.Stages', '{"properties":{"Name":"Stage 2"}}')
check('adding a child', status == 200 and #patch._kids[1]._kids == 2 and patch._kids[1]._kids[2]._props.NAME == 'Stage 2', json(body))
status, body = T.answer('DELETE', '/api/v1/object?path=Patch.Stages.2')
check('deleting', status == 200 and #patch._kids[1]._kids == 1, json(body))

-- The show by path ---------------------------------------------------------

status, body = T.answer('GET', '/api/v1/show?props=0')
check('show is ShowData', status == 200 and body.class == 'ShowData' and body.href == '/api/v1/show', json(body))
local hrefs = {}
for _, child in ipairs(body.children or {}) do hrefs[child.name] = child.href end
check('show names its own children by name', hrefs.LivePatch == '/api/v1/show/LivePatch' and hrefs.DataPools == '/api/v1/show/DataPools'
  and hrefs.Masters == '/api/v1/show/Masters', json(body.children))
status, body = T.answer('GET', '/api/v1/show/DataPool/Sequences/12?depth=0')
check('a number in a path is the pool number, not the place', status == 200 and body.name == 'Sequence 12', json(body))
status, body = T.answer('GET', '/api/v1/show/DataPools/Default/Sequences/7/1.5?props=0')
check('a cue by its number', status == 200 and body.name == 'Chorus', json(body))
check('a cue has its own href', body.href == '/api/v1/show/DataPools/1/Sequences/7/1.5', tostring(body.href))
check('a cue\'s parts by their number', body.children and body.children[2].href == '/api/v1/show/DataPools/1/Sequences/7/1.5/10', json(body.children))
status, body = T.answer('GET', '/api/v1/show/DataPool/Sequences/7/0?depth=0&props=0')
check('cue 0 is CueZero', status == 200 and body.name == 'CueZero', json(body))
status, body = T.answer('GET', '/api/v1/show/DataPool/Sequences/7/OffCue?depth=0&props=0')
check('OffCue by name', status == 200 and body.href == '/api/v1/show/DataPools/1/Sequences/7/OffCue', json(body))
status, body = T.answer('GET', '/api/v1/show/DataPool/Sequences/99')
check('a path to nothing is 404 under /show', status == 404, json(body))
status, body = T.answer('GET', '/api/v1/showthing')
check('/showthing is not a show path', status == 404, json(body))
status, body = T.answer('GET', '/api/v1/show/LivePatch/FixtureTypes/2?depth=0&only=NAME')
check('show reaches the patch', status == 200 and body.class == 'FixtureType' and body.no == 2 and body.href == '/api/v1/show/LivePatch/FixtureTypes/2', json(body))

T.state.allowed.update = false
status, body = T.answer('PATCH', '/api/v1/show/DataPool/Sequences/12', '{"properties":{"Name":"Intro"}}')
check('updating by path is refused until allowed', status == 403, json(body))
T.state.allowed.update = true
status, body = T.answer('PATCH', '/api/v1/show/DataPool/Sequences/12', '{"properties":{"Name":"Intro"}}')
check('updating by path once allowed', status == 200 and stopped._props.NAME == 'Intro', json(body))
stopped._props.NAME = 'Sequence 12'

-- Sequences and playback ------------------------------------------------------

status, body = T.answer('GET', '/api/v1/sequences')
local s = body.sequences or {}
check('sequences lists them all', status == 200 and #s == 2 and s[1].no == 7 and s[2].no == 12, json(body))
check('a sequence counts its cues, not OffCue or CueZero', s[1] and s[1].cueCount == 2, json(s[1]))
check('a sequence says if it is running, and its fader', s[1] and s[1].running == true and s[1].fader == 80 and s[2].running == false, json(s))
check('a sequence names its current cue', s[1] and s[1].currentCue.number == 1.5 and s[1].currentCue.name == 'Chorus'
  and s[1].currentCue.href == '/api/v1/show/DataPools/1/Sequences/7/1.5', json(s[1]))
check('the list leaves out settings', s[1] and s[1].tracking == nil and s[1].cues == nil, json(s[1]))
status, body = T.answer('GET', '/api/v1/sequences?running=1')
check('sequences?running=1 lists only those running', status == 200 and #body.sequences == 1 and body.sequences[1].no == 7, json(body))

status, body = T.answer('GET', '/api/v1/sequences/7')
local cues = body.cues or {}
check('a sequence with its cues', status == 200 and #cues == 2 and cues[1].number == 1 and cues[2].number == 1.5, json(body))
check('a sequence with its settings', body.priority == 'LTP' and body.tracking == true and body.wrapAround == false and body.restartMode == 'First Cue', json(body))
local c = cues[2] or {}
check('a cue\'s timing as numbers, from part 0', c.inFade == 0.5 and c.outFade == 1 and c.inDelay == 0, json(c))
check('a cue\'s trigger, command and note', c.trigger and c.trigger.type == 'Follow' and c.trigger.time == 2 and c.command == 'Macro 3' and c.note == 'big', json(c))
check('a cue\'s parts', c.parts and #c.parts == 2 and c.parts[2].part == 10 and c.parts[2].inDelay == 0.25, json(c.parts))
status, body = T.answer('GET', '/api/v1/sequences/8')
check('an unknown sequence is 404', status == 404, json(body))

status, body = T.answer('GET', '/api/v1/playback')
check('playback lists what is running', status == 200 and #body.running == 1 and body.running[1].no == 7, json(body))
check('playback names the selected sequence and page', body.selectedSequence and body.selectedSequence.no == 7
  and body.page and body.page.name == 'Main' and body.page.href == '/api/v1/show/DataPools/1/Pages/1', json(body))

-- Timecodes --------------------------------------------------------------------

status, body = T.answer('GET', '/api/v1/timecodes')
local tc = body.timecodes and body.timecodes[1] or {}
check('timecodes lists them, with the one selected', status == 200 and body.selectedTimecode == 5 and tc.no == 5 and tc.name == 'Song', json(body))
check('a timecode says where its cursor is', tc.cursor == '1m2:15' and tc.cursorSeconds == 62.5, json(tc))
check('a timecode\'s offset in seconds', tc.offsetSeconds == 10 and tc.frameReadout == 'S1<30 fps>', json(tc))
local tracks = tc.tracks or {}
check('a timecode\'s tracks, keyed by group and track', #tracks == 2 and tracks[1].key == '1.1' and tracks[2].key == '1.2' and tracks[1].target == nil, json(tracks))
check('a track\'s target, events and cues', tracks[2] and tracks[2].target.no == 7 and tracks[2].target.href == '/api/v1/show/DataPools/1/Sequences/7'
  and tracks[2].eventCount == 3 and tracks[2].cueCount == 2, json(tracks[2]))
status, body = T.answer('GET', '/api/v1/timecodes/5')
check('one timecode', status == 200 and body.no == 5 and #body.tracks == 2, json(body))
status, body = T.answer('GET', '/api/v1/timecodes/5/tracks/1.2/events')
local ev = body.events or {}
check('a track\'s events, in time order', status == 200 and #ev == 3 and ev[1].timeSeconds == 0.5 and ev[2].timeSeconds == 12.5 and ev[3].timeSeconds == 20, json(body))
check('an event\'s token and cue', ev[2] and ev[2].token == 'Go+' and ev[2].cue.number == 1.5 and ev[2].cue.name == 'Chorus'
  and ev[2].cue.href == '/api/v1/show/DataPools/1/Sequences/7/1.5', json(ev[2]))
check('an event that fires no cue has none', ev[3] and ev[3].token == 'Off' and ev[3].cue == nil, json(ev[3]))
check('events say the offset and target', body.offsetSeconds == 10 and body.target and body.target.name == 'Song', json(body))
status, body = T.answer('GET', '/api/v1/timecodes/5/tracks/9.9/events')
check('an unknown track is 404', status == 404, json(body))
status, body = T.answer('GET', '/api/v1/timecodes/6')
check('an unknown timecode is 404', status == 404, json(body))

-- Changing a timecode's events and markers.
status, body = T.answer('GET', '/api/v1/timecodes/5/tracks/1.2/events')
ev = body.events or {}
check('each event has its id and href', ev[1] and ev[1].id == '1.1.2' and ev[3].id == '1.1.3' and ev[1].href:match('^/api/v1/show/'), json(ev[1]))
status, body = T.answer('GET', '/api/v1/timecodes/5/tracks/1.1/events')
ev = body.events or {}
check('a marker track lists its markers', status == 200 and #ev == 2 and ev[1].id == '1' and ev[1].timeSeconds == 30
  and ev[1].durationSeconds == 4 and ev[1].name == 'Chorus', json(body))
check('a marker with no length has no duration', ev[2] and ev[2].name == 'Point' and ev[2].durationSeconds == nil, json(ev[2]))
status, body = T.answer('GET', '/api/v1/timecodes/5')
check('a marker track counts its markers', body.tracks and body.tracks[1].eventCount == 2, json(body.tracks))
T.state.allowed.update = false
status, body = T.answer('PATCH', '/api/v1/timecodes/5/tracks/1.2/events/1.1.3', '{"timeSeconds": 25}')
check('changing an event needs updating allowed', status == 403, json(body))
T.state.allowed.update = true
status, body = T.answer('PATCH', '/api/v1/timecodes/5/tracks/1.2/events/1.1.3', '{"timeSeconds": 25, "cue": 1, "token": "Goto"}')
check('an event\'s time, cue and token change', status == 200 and body.id == '1.1.3' and body.timeSeconds == 25 and body.cue and body.cue.number == 1
  and body.token == 'Goto', json(body))
status, body = T.answer('PATCH', '/api/v1/timecodes/5/tracks/1.2/events/1.1.3', '{"cue": 99}')
check('a cue its sequence hasn\'t is 400', status == 400, json(body))
status, body = T.answer('PATCH', '/api/v1/timecodes/5/tracks/1.2/events/1.1.3', '{"timeSeconds": -1}')
check('a time before 0 is 400', status == 400, json(body))
status, body = T.answer('PATCH', '/api/v1/timecodes/5/tracks/1.2/events/9.9.9', '{"timeSeconds": 1}')
check('an unknown event is 404', status == 404, json(body))
status, body = T.answer('POST', '/api/v1/timecodes/5/tracks/1.2/events', '{"timeSeconds": 30, "cue": 1.5}')
check('an event is added to the first sub-track', status == 200 and body.id == '1.1.4' and body.timeSeconds == 30 and body.cue.number == 1.5, json(body))
status, body = T.answer('POST', '/api/v1/timecodes/5/tracks/1.2/events', '{"cue": 1.5}')
check('an event needs its time', status == 400, json(body))
status, body = T.answer('DELETE', '/api/v1/timecodes/5/tracks/1.2/events/1.1.4')
check('an event is deleted, and answers what it was', status == 200 and body.deleted and body.deleted.timeSeconds == 30, json(body))
status, body = T.answer('GET', '/api/v1/timecodes/5/tracks/1.2/events')
check('and is gone', #(body.events or {}) == 3, json(body))
status, body = T.answer('POST', '/api/v1/timecodes/5/tracks/1.1/events', '{"timeSeconds": 60, "name": "Outro"}')
check('a marker is added', status == 200 and body.id == '3' and body.timeSeconds == 60 and body.name == 'Outro', json(body))
status, body = T.answer('PATCH', '/api/v1/timecodes/5/tracks/1.1/events/3', '{"durationSeconds": 0}')
check('a duration of 0 is 400: grandMA3 won\'t take it', status == 400, json(body))
status, body = T.answer('PATCH', '/api/v1/timecodes/5/tracks/1.1/events/3', '{"durationSeconds": 8}')
check('a marker\'s duration changes', status == 200 and body.durationSeconds == 8, json(body))
status, body = T.answer('DELETE', '/api/v1/timecodes/5/tracks/1.1/events/3')
check('a marker is deleted', status == 200 and body.deleted and body.deleted.name == 'Outro', json(body))

-- Changing a cue's timing.
status, body = T.answer('PATCH', '/api/v1/sequences/7/cues/1', '{"inFade": 2, "outDelay": 0.5, "name": "Verse 2", "command": "Macro 1"}')
check('a cue\'s timing, command and name change', status == 200 and body.inFade == 2 and body.outDelay == 0.5 and body.name == 'Verse 2'
  and body.command == 'Macro 1', json(body))
status, body = T.answer('PATCH', '/api/v1/sequences/7/cues/1', '{"inFade": "slow"}')
check('a fade that isn\'t seconds is 400', status == 400, json(body))
status, body = T.answer('PATCH', '/api/v1/sequences/7/cues/99', '{"inFade": 1}')
check('an unknown cue is 404', status == 404, json(body))
status, body = T.answer('PATCH', '/api/v1/sequences/7/cues/1.5/parts/10', '{"inDelay": 1}')
check('a part\'s timing changes', status == 200 and body.part == 10 and body.inDelay == 1, json(body))
status, body = T.answer('PATCH', '/api/v1/sequences/7/cues/1.5/parts/3', '{"inDelay": 1}')
check('an unknown part is 404', status == 404, json(body))

-- The pools ----------------------------------------------------------------------

status, body = T.answer('GET', '/api/v1/appearances')
local ap = body.appearances and body.appearances[1] or {}
check('appearances with their colours', status == 200 and ap.no == 5 and ap.color.r == 1 and ap.color.g == 0.5 and ap.color.hex == '#FF8000FF'
  and ap.imageColor == '#FF8000FF' and ap.backColor == nil and ap.imageMode == 'Bar', json(ap))
check('an appearance\'s image', ap.image and ap.image.name == 'Logo' and ap.image.href == '/api/v1/show/MediaPools/Images/1', json(ap.image))

status, body = T.answer('GET', '/api/v1/macros')
local mc = body.macros and body.macros[1] or {}
check('macros with their line counts and appearance', status == 200 and mc.no == 3 and mc.lineCount == 2 and mc.appearance.name == 'Orange', json(body))
status, body = T.answer('GET', '/api/v1/macros/3')
check('a macro\'s lines', status == 200 and #body.lines == 2 and body.lines[1].command == 'SetGlobalVariable SONG "A"' and body.lines[2].wait == '0.10'
  and body.lines[2].enabled == false, json(body))
status, body = T.answer('GET', '/api/v1/macros/4')
check('an unknown macro is 404', status == 404)

status, body = T.answer('GET', '/api/v1/groups')
check('groups', status == 200 and body.groups[1].no == 161 and body.groups[1].note == 'all of them' and body.groups[1].fixtureCount == 2, json(body))
status, body = T.answer('GET', '/api/v1/groups/161')
check('a group lists its fixtures', status == 200 and body.fixtureCount == 2 and body.fixtures[1].fid == 101 and body.fixtures[1].name == 'Bar 1'
  and body.fixtures[1].href and body.fixtures[2].grid.x == 1 and body.fixtures[2].fid == nil, json(body))
status, body = T.answer('GET', '/api/v1/show/DataPool/Sequences?limit=1')
check('a limit cuts the children short', status == 200 and #body.children == 1 and body.truncated == true and body.childCount == 2, json(body))
status, body = T.answer('GET', '/api/v1/show/DataPool/Sequences?offset=1')
check('an offset pages through them', status == 200 and #body.children == 1 and body.children[1].no == 12 and body.offset == 1 and not body.truncated, json(body))
status, body = T.answer('GET', '/api/v1/groups/161?offset=1&limit=5')
check('a group pages its fixtures', status == 200 and body.fixtureCount == 2 and body.offset == 1 and #body.fixtures == 1 and body.fixtures[1].grid.x == 1, json(body))
status = T.answer('GET', '/api/v1/groups/9')
check('a missing group is 404', status == 404)

status, body = T.answer('GET', '/api/v1/presets')
check('preset pools with their counts', status == 200 and body.pools[1].name == 'Color' and body.pools[1].count == 2, json(body))
status, body = T.answer('GET', '/api/v1/presets/Color')
check('a preset pool by name', status == 200 and #body.presets == 2 and body.presets[1].name == 'Red'
  and body.presets[1].href == '/api/v1/show/DataPools/1/PresetPools/4/11', json(body))
status, body = T.answer('GET', '/api/v1/presets/4')
check('a preset pool by number', status == 200 and body.name == 'Color', json(body))
status, body = T.answer('GET', '/api/v1/presets/Gobo')
check('an unknown preset pool is 404', status == 404)

status, body = T.answer('GET', '/api/v1/pages')
check('pages with their executor counts', status == 200 and body.pages[1].no == 1 and body.pages[1].executorCount == 1, json(body))
status, body = T.answer('GET', '/api/v1/pages/1')
local ex = body.executors and body.executors[1] or {}
check('a page\'s executors', status == 200 and ex.no == 101 and ex.id == '1.101' and ex.object.class == 'Sequence' and ex.object.no == 7, json(ex))
check('an executor\'s fader, key and whether it runs', ex.fader == 80 and ex.key == 'Go+' and ex.faderFunction == 'Master' and ex.running == true, json(ex))

status, body = T.answer('GET', '/api/v1/timers')
local tm = body.timers and body.timers[1] or {}
check('timers, their times as shown', status == 200 and tm.no == 25 and tm.mode == 'Countdown' and tm.remaining == '2:00.00' and tm.countdown == '2:00.00', json(tm))

status, body = T.answer('GET', '/api/v1/masters')
check('masters by pool, with their values', status == 200 and body.grand and body.grand[1].name == 'Master' and body.grand[1].value == 75, json(body))

status, body = T.answer('GET', '/api/v1/images')
check('images', status == 200 and body.images[1].no == 1 and body.images[1].fileName == 'logo.png' and body.images[1].fileSize == '14kB'
  and body.images[1].source == 'Showfile' and body.images[1].href and body.images[1].filePath == nil, json(body))
status, body = T.answer('GET', '/api/v1/images/1')
check('an image', status == 200 and body.width == 128 and body.filePath == 'C:/media/images' and body.resource == false, json(body))
check('onPC has no SFTP', body.sftpPath == nil, json(body))
local realPath = image.FILEPATH
HOST.type, HOST.model, HOST.os, HOST.root = 'Console', 'FullSize', 'Linux', '/home/ma/MALightingTechnology'
image.FILEPATH = '/home/ma/MALightingTechnology/gma3_library/media/images'
status, body = T.answer('GET', '/api/v1/images/1')
check('on a console, its SFTP path', body.sftpPath == '/gma3_library/media/images/logo.png', json(body))
status, body = T.answer('GET', '/api/v1/info')
check('info says which console', body.host.type == 'Console' and body.host.model == 'FullSize' and body.host.os == 'Linux', json(body))
image.FILEPATH = 'gdtf_generic'
status, body = T.answer('GET', '/api/v1/images/1')
check('a file outside grandMA3\'s folder has no SFTP path', body.sftpPath == nil, json(body))
HOST.type, HOST.model, HOST.os, HOST.root = 'onPC', 'Undefined', 'Windows', 'C:/ProgramData/MALightingTechnology'
image.FILEPATH = realPath
status, body = T.answer('GET', '/api/v1/info')
check('info on onPC has no model', body.host.type == 'onPC' and body.host.model == nil and body.host.os == 'Windows', json(body))
status, body = T.answer('GET', '/api/v1/videos/2')
check('a video', status == 200 and body.source == 'NDI' and body.ndiSource == 'CAMERA' and body.filePath == nil, json(body))
status, body = T.answer('GET', '/api/v1/sounds')
check('no sounds is an empty list', status == 200 and json(body) == '{"sounds":[]}', json(body))
status, body = T.answer('GET', '/api/v1/meshes/1')
check('a mesh', status == 200 and body.vertices == 24 and body.triangles == 12 and body.resource == true and body.dimension == '1.00,1.00,1.00m', json(body))
status = T.answer('GET', '/api/v1/gobos')
check('a pool the show has not got is 404', status == 404)
status = T.answer('GET', '/api/v1/images/9')
check('a missing image is 404', status == 404)

-- Playback: off until allowed, then each action is the operator's command.
status, body = T.answer('POST', '/api/v1/sequences/7/go')
check('playback is off until allowed', status == 403, json(body))
T.state.allowed.playback = true
status, body = T.answer('POST', '/api/v1/sequences/7/go')
check('a sequence goes', status == 200 and body.command == 'Go+ Sequence 7' and commands[#commands] == 'Go+ Sequence 7', json(body))
T.answer('POST', '/api/v1/sequences/7/goback'); T.answer('POST', '/api/v1/sequences/7/pause'); T.answer('POST', '/api/v1/sequences/7/off')
check('a sequence goes back, pauses and stops', commands[#commands - 2] == 'Go- Sequence 7' and commands[#commands - 1] == 'Pause Sequence 7' and commands[#commands] == 'Off Sequence 7')
status, body = T.answer('POST', '/api/v1/sequences/7/goto', '{"cue":1.5}')
check('a sequence goes to a cue', status == 200 and commands[#commands] == 'Goto Sequence 7 Cue 1.5', json(body))
status = T.answer('POST', '/api/v1/sequences/7/goto', '{"cue":4}')
check('going to a missing cue is 404', status == 404)
status = T.answer('POST', '/api/v1/sequences/7/goto', '{}')
check('going to no cue is 400', status == 400)
status = T.answer('POST', '/api/v1/sequences/7/dance')
check('an unknown action is 404', status == 404)
status = T.answer('POST', '/api/v1/sequences/99/go')
check('a missing sequence is 404', status == 404)
status, body = T.answer('POST', '/api/v1/sequences/12/fader', '{"value":40}')
check('a sequence master fader', status == 200 and body.value == 40 and body.fader == 'master' and stopped._token == 'FaderMaster', json(body))
status, body = T.answer('POST', '/api/v1/sequences/12/fader', '{"value":60,"fader":"rate"}')
check('another fader by name', status == 200 and stopped._token == 'FaderRate', json(body))
status = T.answer('POST', '/api/v1/sequences/12/fader', '{"value":60,"fader":"loud"}')
check('an unknown fader is 400', status == 400)
status = T.answer('POST', '/api/v1/sequences/12/fader', '{"value":101}')
check('a fader past 100 is 400', status == 400)
status, body = T.answer('POST', '/api/v1/pages/1/executors/101/off')
check('an executor', status == 200 and commands[#commands] == 'Off Page 1.101', json(body))
status, body = T.answer('POST', '/api/v1/pages/1/executors/101/press')
check('pressing a key runs its function', status == 200 and commands[#commands] == 'Go+ Page 1.101', json(body))
local before = #commands
status, body = T.answer('POST', '/api/v1/pages/1/executors/101/release')
check('releasing a Go+ key does nothing', status == 200 and #commands == before and body.command == nil, json(body))
executor.KEYPRESS = 'Swop'
T.answer('POST', '/api/v1/pages/1/executors/101/press'); T.answer('POST', '/api/v1/pages/1/executors/101/release')
check('a held key is on while pressed (Swop is Swap)', commands[#commands - 1] == 'Swap On Page 1.101' and commands[#commands] == 'Swap Off Page 1.101')
executor.KEYPRESS = 'Top'; executor.KEYUNPRESS = 'Off'
T.answer('POST', '/api/v1/pages/1/executors/101/release')
check('a key set to do something on release does it', commands[#commands] == 'Off Page 1.101')
executor.KEYUSECUSTOMCOMMAND = 'Yes'; executor.KEYCOMMAND = 'Goto Page 1.101 Cue 3'
T.answer('POST', '/api/v1/pages/1/executors/101/press')
check('a custom key command runs as read', commands[#commands] == 'Goto Page 1.101 Cue 3')

-- The programmer's modes.
status, body = T.answer('POST', '/api/v1/programmer/highlight', '{"on": true}')
check('a mode on', status == 200 and commands[#commands] == 'Highlight On', json(body))
status, body = T.answer('POST', '/api/v1/programmer/freeze', '{"on": false}')
check('a mode off', status == 200 and commands[#commands] == 'Freeze Off', json(body))
status, body = T.answer('POST', '/api/v1/programmer/solo')
check('a mode toggled, as its key does', status == 200 and commands[#commands] == 'Solo', json(body))
status, body = T.answer('POST', '/api/v1/programmer/blind', '{"on": "yes"}')
check('on that isn\'t true or false is 400', status == 400, json(body))
status, body = T.answer('POST', '/api/v1/programmer/lowlight')
check('a mode it hasn\'t is 404', status == 404, json(body))
status, body = T.answer('POST', '/api/v1/programmer/clear')
check('clear, as its key does', status == 200 and commands[#commands] == 'Clear', json(body))
status, body = T.answer('POST', '/api/v1/programmer/clear', '{"scope": "all"}')
check('clear all', status == 200 and commands[#commands] == 'ClearAll', json(body))
status, body = T.answer('POST', '/api/v1/programmer/clear', '{"scope": "everything"}')
check('a clear it hasn\'t is 400', status == 400, json(body))
T.state.allowed.playback = false
status, body = T.answer('POST', '/api/v1/programmer/blind')
check('a mode needs playback allowed', status == 403, json(body))
T.state.allowed.playback = true
executor.KEYUSECUSTOMCOMMAND = 'No'; executor.KEYPRESS = 'Goto'
status = T.answer('POST', '/api/v1/pages/1/executors/101/press')
check('a Goto key, which asks for a cue, is 400', status == 400)
executor.KEYPRESS = 'Go+'; executor.KEYUNPRESS = ''
status, body = T.answer('POST', '/api/v1/pages/1/executors/101/fader', '{"value":25}')
check('an executor fader', status == 200 and executor._fader == 25, json(body))
status = T.answer('POST', '/api/v1/pages/1/executors/102/go')
check('a missing executor is 404', status == 404)
status, body = T.answer('POST', '/api/v1/masters/grand/1/fader', '{"value":50}')
check('the grand master', status == 200 and grandMaster._fader == 50, json(body))
grandMaster._fader = 89.999997
status, body = T.answer('GET', '/api/v1/masters')
check('a master reads its fader, to hundredths, not the truncated NormedValue', status == 200 and body.grand[1].value == 90, json(body))
rawset(running, '_running', false)
status, body = T.answer('GET', '/api/v1/pages/1')
check('a stopped executor says it is not running', status == 200 and body.executors[1].running == false, json(body))
rawset(running, '_running', true)
status = T.answer('POST', '/api/v1/masters/grand/1/fader', '{"value":50,"fader":"rate"}')
check('a master has only its master fader', status == 400)
status = T.answer('POST', '/api/v1/masters/loud/1/fader', '{"value":50}')
check('missing masters are 404', status == 404)
status, body = T.answer('POST', '/api/v1/timecodes/5/goto', '{"seconds":12.5}')
check('a timecode goes to a time', status == 200 and body.seconds == 12.5 and timecode.CURSOR == '12.500', json(body))
status = T.answer('POST', '/api/v1/timecodes/5/goto', '{"seconds":-1}')
check('a time before its start is 400', status == 400)
timecode.CURSOR = '1m2:15'
T.answer('POST', '/api/v1/timecodes/5/go')
check('a timecode', commands[#commands] == 'Go+ Timecode 5')
T.answer('POST', '/api/v1/timers/25/pause')
check('a timer', commands[#commands] == 'Pause Timer 25')
T.answer('POST', '/api/v1/macros/3/go')
check('a macro', commands[#commands] == 'Go+ Macro 3')
status = T.answer('POST', '/api/v1/macros/3/off')
check('a macro only goes', status == 404)
local realCmd = Cmd
Cmd = function() return 'Illegal Command' end
status, body = T.answer('POST', '/api/v1/macros/3/go')
check('a command grandMA3 refuses is 400', status == 400 and body.error:find('Illegal Command', 1, true), json(body))
Cmd = realCmd

local realDataPool = DataPool
DataPool = function() error('something broke') end
status, body = T.answer('GET', '/api/v1/sequences')
check('a failure inside the plugin is 500 with where to report it', status == 500
  and body.error:find('something broke', 1, true) and body.report:find('/issues$'), json(body))
DataPool = realDataPool

-- The request log: the newest first, kept to 100, and to the System Monitor
-- only when ticked, apart from a 500, which always goes to the command line
-- history too, in red, with where to report it.
local printed, errored = {}, {}
local realEcho, realErrPrintf = Echo, ErrPrintf
Echo = function(line) printed[#printed + 1] = line end
ErrPrintf = function(line) errored[#errored + 1] = line end
T.state.recent, T.state.logRequests = nil, false
T.logRequest('GET', '/api/v1/info', 200, 3, {})
check('a request is not printed unless ticked', #printed == 0)
T.state.logRequests = true
T.logRequest('GET', '/api/v1/nothing', 404, 1, { error = 'Unknown path /api/v1/nothing' })
check('a request is printed when ticked', printed[1] and printed[1]:find('GET /api/v1/nothing 404 (1 ms): Unknown path', 1, true), printed[1])
T.state.logRequests = false
T.logRequest('POST', '/api/v1/macros/3/go', 500, 2, { error = 'something broke' })
check('a 500 is always printed, in red, with where to report it', #printed == 1 and errored[1]
  and errored[1]:find('500 (2 ms): something broke. Please report it: https://github.com/garethnunns/mason/issues', 1, true), errored[1])
Echo, ErrPrintf = realEcho, realErrPrintf
status, body = T.answer('GET', '/api/v1/log')
check('GET /log lists the newest first', status == 200 and body.logging == false and #body.requests == 3
  and body.requests[1].status == 500 and body.requests[1].error == 'something broke'
  and body.requests[3].path == '/api/v1/info' and body.requests[3].error == nil
  and body.requests[1].time:match('^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$'), json(body))
for i = 1, 120 do T.logRequest('GET', '/api/v1/info', 200, 0, {}) end
status, body = T.answer('GET', '/api/v1/log')
check('the log keeps the last 100', #body.requests == 100)
T.state.recent = nil
status, body = T.answer('GET', '/api/v1/log')
check('an empty log is a list', T.encode(body) == '{"logging":false,"requests":[]}', T.encode(body))

status, body = T.answer('GET', '/api/v1/system')
check('system: its build', status == 200 and body.serialNumber == 'AB12CD34EF56GH78IJ90' and body.host.revision == 'Rev1'
  and body.software.version == '2.5.1.0' and body.software.built == '2026-10-06T17:36:13' and body.software.gitDate == '2026-10-06T09:55:15+02:00'
  and body.software.releaseType == 'Release' and #body.software.gitHash == 40, json(body))
check('system: parameters, patch and memory', body.parameters.used == 56864 and body.parameters.available == 0
  and body.patch.fixtures == 658 and body.patch.subfixtures == 17783
  and body.memory.showData.usedBytes == 501009780 and body.memory.showData.maxBytes == 10737418240
  and body.memory.mediaPools.usedBytes == 115177631 and body.memory.mediaPools.maxBytes == 314572800, json(body))
check('system: drives', #body.drives == 2 and body.drives[1].name == 'Internal' and body.drives[1].selected == true
  and body.drives[1].freeMB == 971604 and body.drives[2].totalMB == 119068 and body.drives[2].selected == false
  and body.drives[2].type == 'Removeable', json(body.drives))
check('system: network', body.network.hostName == 'FOH' and body.network.sftp == true and body.network.ip == '192.168.1.20'
  and body.network.counts.console == 1 and body.network.counts.onPC == 1 and body.network.counts.pu == 0 and body.network.counts.node == 0
  and #body.network.stations == 2 and body.network.stations[1].type == 'Console' and body.network.stations[2].ip == nil, json(body.network))

-- Network ----------------------------------------------------------------------

T.state.allowed = { read = true, create = false, update = false, delete = false, playback = false }
status, body = T.answer('GET', '/api/v1/network')
check('network: its settings', status == 200 and body.hostName == 'FOH' and body.session == 'Summer Tour' and body.enableNetwork == true
  and body.enableRemoteHid == false and body.masterPriority == 'Low' and body.sessionManager == true, json(body))
check('network: sessions and stations', #body.sessions == 1 and body.sessions[1].name == 'Summer Tour@Local'
  and #body.stations == 2 and body.stations[1].type == 'Console' and body.stations[1].session == 'Summer Tour' and body.stations[2].ip == nil, json(body))
check('network: interfaces, with their addresses', #body.interfaces == 1 and body.interfaces[1].name == 'eth0' and body.interfaces[1].link == true
  and body.interfaces[1].ips[1].ip == '192.168.1.20' and body.interfaces[1].speedMbs == 1000, json(body.interfaces))
status, body = T.answer('PATCH', '/api/v1/network', '{"enableRemoteHid":true}')
check('network: changing a setting needs updating allowed', status == 403, json(body))
T.state.allowed.update = true
status, body = T.answer('PATCH', '/api/v1/network', '{"enableRemoteHid":true,"masterPriority":"High"}')
check('network: changing settings', status == 200 and manet._props.ENABLEREMOTEHID == 'Yes' and body.masterPriority == 'High', json(body))
status, body = T.answer('PATCH', '/api/v1/network', '{"masterPriority":"Loud"}')
check('network: a value grandMA3 won\'t take is refused', status == 400 and body.error:find('Loud') and manet._props.MASTERPRIORITY == 'High', json(body))
status, body = T.answer('PATCH', '/api/v1/network', '{"hostName":"Other"}')
check('network: a read-only one is refused', status == 400 and manet._props.HOSTNAME == 'FOH', json(body))
status, body = T.answer('PATCH', '/api/v1/network', '{"session":"Winter Tour"}')
check('network: changing session needs everything allowed', status == 403 and manet._props.SESSION == 'Summer Tour', json(body))
T.state.allowed.create = true; T.state.allowed.delete = true
status, body = T.answer('PATCH', '/api/v1/network', '{"session":"Winter Tour","enableNetwork":true}')
check('network: joining a session, everything allowed', status == 200 and body.session == 'Winter Tour', json(body))
manet._props.SESSION = 'Summer Tour'

-- In & Out ---------------------------------------------------------------------

T.state.allowed = { read = true, create = false, update = false, delete = false, playback = false }
status, body = T.answer('GET', '/api/v1/inout')
check('in & out: every section, with counts', status == 200 and body.osc.enableInput == true and body.osc.linesCount == 1
  and body.psn.systemsCount == 0 and body.mvrxchange.groupName == 'Default' and body.remotes.dmx.remotesCount == 1
  and body.remotes.midi.enabled == false, json(body))
status, body = T.answer('GET', '/api/v1/inout/osc')
check('osc: settings and lines', status == 200 and body.enableOutput == false and body.preferredIp == '192.168.1.1/24'
  and #body.lines == 1 and body.lines[1].port == 8000 and body.lines[1].send == true and body.lines[1].prefix == nil, json(body))
status, body = T.answer('GET', '/api/v1/inout/osc/1')
check('osc: one line', status == 200 and body.no == 1 and body.name == 'Show control' and body.destinationIp == '192.168.1.50', json(body))
status, body = T.answer('GET', '/api/v1/inout/osc/9')
check('osc: a line not there is 404', status == 404, json(body))
status, body = T.answer('POST', '/api/v1/inout/osc', '{"port":9000}')
check('osc: adding a line needs creating allowed', status == 403 and #oscBase._kids == 1, json(body))
T.state.allowed.create = true
status, body = T.answer('POST', '/api/v1/inout/osc', '{"name":"Lighting desk","mode":"TCP","port":9000,"destinationIp":"10.0.0.5","send":true}')
check('osc: adding a line, set as sent', status == 200 and body.no == 2 and body.name == 'Lighting desk' and body.mode == 'TCP'
  and body.port == 9000 and oscBase._kids[2]._props.SEND == 'Yes', json(body))
status, body = T.answer('POST', '/api/v1/inout/osc', '{"name":"Broken","mode":"Carrier pigeon"}')
check('osc: a line grandMA3 won\'t take is not added', status == 400 and #oscBase._kids == 2 and body.error:find('Carrier pigeon'), json(body))
status, body = T.answer('POST', '/api/v1/inout/osc', '{"prot":9000}')
check('osc: a field it hasn\'t got is refused, and nothing added', status == 400 and #oscBase._kids == 2 and body.error == 'An OSC line has no prot', json(body))
status, body = T.answer('POST', '/api/v1/inout/osc', '{"port":"nine thousand"}')
check('osc: a number has to be one', status == 400 and body.error == 'port is a number', json(body))
T.state.allowed.update = true
status, body = T.answer('PATCH', '/api/v1/inout/osc/2', '{"port":9001,"receive":true}')
check('osc: changing a line', status == 200 and body.port == 9001 and body.receive == true, json(body))
status, body = T.answer('PATCH', '/api/v1/inout/osc/2', '{"receive":"yes"}')
check('osc: true or false has to be one', status == 400 and body.error == 'receive is true or false', json(body))
status, body = T.answer('PATCH', '/api/v1/inout/osc', '{"enableOutput":true}')
check('osc: changing its settings', status == 200 and body.enableOutput == true and oscBase._props.ENABLEOUTPUT == 'Yes', json(body))
status, body = T.answer('DELETE', '/api/v1/inout/osc/2')
check('osc: deleting a line needs deleting allowed', status == 403 and #oscBase._kids == 2, json(body))
T.state.allowed.delete = true
status, body = T.answer('DELETE', '/api/v1/inout/osc/2')
check('osc: deleting a line says what it was', status == 200 and #oscBase._kids == 1 and body.deleted.name == 'Lighting desk', json(body))
status, body = T.answer('GET', '/api/v1/inout/mvrxchange')
check('mvr-xchange: settings, and no list', status == 200 and body.enabled == false and body.lines == nil, json(body))
status, body = T.answer('POST', '/api/v1/inout/mvrxchange', '{}')
check('mvr-xchange: has nothing to add', status == 404, json(body))
status, body = T.answer('GET', '/api/v1/inout/smoke')
check('in & out: a section it hasn\'t got is 404', status == 404, json(body))

status, body = T.answer('GET', '/api/v1/inout/remotes')
check('remotes: every kind', status == 200 and #body.dmx.remotes == 1 and #body.midi.remotes == 0 and body.dc.enabled == false, json(body))
status, body = T.answer('GET', '/api/v1/inout/remotes/dmx/1')
check('remotes: one, with its target', status == 200 and body.name == 'House lights' and body.address == '10.001'
  and body.target.class == 'MasterGrand' and body.target.address == 'Master 2.1' and body.triggerOn == 'BFFFFF', json(body))
status, body = T.answer('POST', '/api/v1/inout/remotes/dmx', '{"name":"Song fader","target":"Sequence 7","address":"10.002"}')
check('remotes: adding one aimed at an object by its address', status == 200 and body.no == 2 and body.target.no == 7
  and dmxRemotes._kids[2]._props.TARGET == running, json(body))
status, body = T.answer('PATCH', '/api/v1/inout/remotes/dmx/2', '{"target":"Sequence 99"}')
check('remotes: an address to nothing is refused', status == 400 and body.error == 'Nothing at Sequence 99 for target', json(body))
status, body = T.answer('PATCH', '/api/v1/inout/remotes/dmx/2', '{"target":""}')
check('remotes: "" aims it at nothing', status == 200 and body.target == nil and dmxRemotes._kids[2]._props.TARGET == nil, json(body))
status, body = T.answer('DELETE', '/api/v1/inout/remotes/dmx/2')
check('remotes: deleting one', status == 200 and #dmxRemotes._kids == 1, json(body))
status, body = T.answer('GET', '/api/v1/inout/remotes/smoke')
check('remotes: a kind it hasn\'t got is 404', status == 404, json(body))

-- DMX Protocols ----------------------------------------------------------------

status, body = T.answer('GET', '/api/v1/dmxprotocols')
check('dmx protocols: both, with counts', status == 200 and body.artnet.enableOutput == true and body.artnet.lineCount == 1
  and body.artnet.nodeCount == 2 and body.sacn.dataValid == true and body.sacn.lineCount == 0 and body.artnet.lines == nil, json(body))
status, body = T.answer('GET', '/api/v1/dmxprotocols/artnet')
check('art-net: settings, lines and nodes', status == 200 and body.artPollRate == 3 and #body.lines == 1 and body.lines[1].amount == 4
  and body.lines[1].mode == 'Output Broadcast' and #body.nodes == 2 and body.nodes[1].properties.IP == '2.0.0.50', json(body))
status, body = T.answer('POST', '/api/v1/dmxprotocols/artnet', '{"localUniverse":5,"amount":2,"subNet":1,"universe":3,"enabled":true}')
check('art-net: adding a line', status == 200 and body.no == 2 and body.localUniverse == 5 and body.subNet == 1
  and artData._kids[2]._props['ART-NETSUB-NET'] == '1', json(body))
status, body = T.answer('PATCH', '/api/v1/dmxprotocols/artnet/2', '{"subscribedNodes":3}')
check('art-net: a read-only field is refused', status == 400 and body.error == 'subscribedNodes can\'t be changed', json(body))
status, body = T.answer('DELETE', '/api/v1/dmxprotocols/artnet/2')
check('art-net: deleting a line', status == 200 and #artData._kids == 1, json(body))
status, body = T.answer('PATCH', '/api/v1/dmxprotocols/sacn', '{"enableInput":true}')
check('sacn: changing its settings', status == 200 and body.enableInput == true and sacn._props.IN == 'Yes', json(body))
status, body = T.answer('DELETE', '/api/v1/dmxprotocols/artnet/nodes')
check('art-net: forgetting its nodes', status == 200 and body.deleted == 2 and #artNodes._kids == 0, json(body))
status, body = T.answer('GET', '/api/v1/dmxprotocols/dmx512')
check('dmx protocols: one it hasn\'t got is 404', status == 404, json(body))

-- Backup -----------------------------------------------------------------------

status, body = T.answer('GET', '/api/v1/backup')
check('backup: the show, autosave and drives', status == 200 and body.show == 'Summer Tour' and body.autosaveInterval == '15 Minutes'
  and body.exportMedia == false and #body.drives == 2 and body.description == nil, json(body))
status, body = T.answer('PATCH', '/api/v1/backup', '{"description":"Arena version","autosaveInterval":"5 Minutes"}')
check('backup: changing description and autosave', status == 200 and body.description == 'Arena version' and body.autosaveInterval == '5 Minutes', json(body))
status, body = T.answer('PATCH', '/api/v1/backup', '{"autosaveInterval":"Hourly"}')
check('backup: an interval grandMA3 won\'t take is refused', status == 400 and globalSettings._props.AUTOSAVEINTERVAL == '5 Minutes', json(body))
status, body = T.answer('PATCH', '/api/v1/backup', '{"description":"Not this","autosave":"Off"}')
check('backup: a field it hasn\'t got changes nothing', status == 400 and showMetaData._props.DESCRIPTION == 'Arena version', json(body))
status, body = T.answer('GET', '/api/v1/backup/shows')
check('backup: the show files, the one loaded marked', status == 200 and body.folder == 'shows' and body.drive.no == 1 and #body.shows == 2
  and body.shows[1].name == 'Summer Tour' and body.shows[1].current == true and body.shows[2].current == nil
  and body.shows[1].sizeBytes == 2048 and body.shows[1].modified == '2026-12-12T17:00:22', json(body))
status, body = T.answer('GET', '/api/v1/backup/shows?folder=backups&drive=2')
check('backup: another folder on another drive', status == 200 and body.path == '/Volumes/SHOW/Backupfiles' and #body.shows == 0, json(body))
status, body = T.answer('GET', '/api/v1/backup/shows?folder=attic')
check('backup: a folder it hasn\'t got is refused', status == 400, json(body))
status, body = T.answer('POST', '/api/v1/backup/shows', '{"name":"Summer Tour v2"}')
check('backup: saving as another name, without being asked', status == 200 and commands[#commands] == 'SaveShow "Summer Tour v2" /NoConfirm', json(body))
status, body = T.answer('POST', '/api/v1/backup/shows')
check('backup: saving the show as it is', status == 200 and commands[#commands] == 'SaveShow', json(body))
status, body = T.answer('POST', '/api/v1/backup/shows', '{"name":"../escape"}')
check('backup: a name with a slash is refused', status == 400, json(body))
status, body = T.answer('DELETE', '/api/v1/backup/shows/Summer%20Tour')
check('backup: the show loaded can\'t be deleted', status == 400 and files['/shows/Showfiles/Summer Tour.show'], json(body))
status, body = T.answer('DELETE', '/api/v1/backup/shows/Winter%20Tour')
check('backup: deleting a show file', status == 200 and body.deleted == 'Winter Tour' and not files['/shows/Showfiles/Winter Tour.show'], json(body))
status, body = T.answer('DELETE', '/api/v1/backup/shows/Winter%20Tour')
check('backup: a show not there is 404', status == 404, json(body))
T.state.allowed.delete = false
files['/shows/Showfiles/Winter Tour.show'] = true
status, body = T.answer('POST', '/api/v1/backup/shows/Winter%20Tour/load')
check('backup: loading needs everything allowed', status == 403 and #indirect == 0, json(body))
T.state.allowed.delete = true
status, body = T.answer('POST', '/api/v1/backup/shows/Winter%20Tour/load', '{"with":["outputStations"]}')
check('backup: loading saves this one first, then loads without asking', status == 200 and commands[#commands] == 'SaveShow' and body.saved == true
  and indirect[#indirect] == 'LoadShow "/shows/Showfiles/Winter Tour.show" /OutputStations /NoConfirm', json(body))
local before = #commands
status, body = T.answer('POST', '/api/v1/backup/newshow', '{"name":"Autumn Tour","save":false}')
check('backup: a new show, not saving this one', status == 200 and #commands == before and body.saved == false
  and indirect[#indirect] == 'NewShow "Autumn Tour" /NoConfirm', json(body))
status, body = T.answer('POST', '/api/v1/backup/shows/Winter%20Tour/load', '{"with":["everything"]}')
check('backup: a part it can\'t load is refused', status == 400, json(body))

-- A timecode whose readout is in seconds shows its cursor in seconds.
timecode._props.FRAMEREADOUT = '<Seconds>'; timecode._props.CURSOR = '1m02.50'
status, body = T.answer('GET', '/api/v1/timecodes/5')
check('a timecode\'s cursor, read out in seconds', status == 200 and body.cursorSeconds == 62.5, json(body))
timecode._props.FRAMEREADOUT = 'S1<30 fps>'; timecode._props.CURSOR = '1m2:15'

status, body = T.answer('PUT', '/api/v1/info')
check('a method a path has not got is 405', status == 405)
status, body = T.answer('GET', '/nothing')
check('an unknown path is 404', status == 404)

check('encode keeps integers whole and escapes text', T.encode(setmetatable({ 1, 2.5, 100.0, 'q"\n', false }, getmetatable(T.decode('[]'))))
  == '[1,2.5,100,"q\\"\\n",false]', T.encode(setmetatable({ 1, 2.5, 100.0, 'q"\n', false }, getmetatable(T.decode('[]')))))
check('encode sorts keys', T.encode({ b = 1, a = { c = 'x' } }) == '{"a":{"c":"x"},"b":1}', T.encode({ b = 1, a = { c = 'x' } }))

local decoded = T.decode('{"a":[1,2.5,-3e2,true,false,null],"b":"x\\u00e9\\n"}')
check('decode', decoded.a[2] == 2.5 and decoded.a[3] == -300 and decoded.a[4] == true and decoded.b == 'x\u{e9}\n')

if failures > 0 then print(failures .. ' failed'); os.exit(1) end
print('all passed')
