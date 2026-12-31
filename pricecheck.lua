-- Price Check: the sale price history of an item on the Market, from the game's web API (v2).
-- API: https://dev.wartale.com/apidocs/v2/ (Marketplace). It needs a character at level 152 or higher on the account.
-- Parts of this come from Boss Timers by taoalu and contributors (MIT, see LICENSE).

local addonName, ns = ...

local SALES_SHOWN = 5             -- the latest sales listed
local CACHE_SECONDS = 60          -- as long as the server keeps its own answers
local SEARCH_PAGES = 5            -- pages of listings searched for an item's name at most
local SUGGESTIONS = 8             -- names suggested when none is exact
local MAX_AGE = 24

local PERIODS = { "week", "month", "lifetime" }
local CURRENCIES = { "GOLD", "COINS" }
local DEFAULTS = { league = 0, period = "month", currency = "GOLD" }
local CURRENCY_NAMES = { GOLD = "gold", COINS = "coins" }
local SOCKET_NAMES = { "Ruby", "Aquamarine", "Emerald", "Topaz", "Amethyst", "Prismatic" }    -- by the API's socket type

local db, window, rowsList, rowTemplate
local elements, shownText, rows = {}, {}, {}

local current                     -- the item on show: { id, name, age, mix, sockets }
local request = 0                 -- answers to any but the latest lookup are dropped
local cache = {}                  -- price_chart answers: key -> { time, result }

---------------------------------------------------------------------------------------------------------------------
-- Formatting
---------------------------------------------------------------------------------------------------------------------

-- 5500000 -> "5,500,000"
local function FormatFull( value )
	local text = ("%d"):format( math.floor( value ) )
	local count
	repeat
		text, count = text:gsub( "^(-?%d+)(%d%d%d)", "%1,%2" )
	until count == 0
	return text
end

-- Three significant digits, cut: 950, 12.3K, 1.23M
local function FormatShort( value )
	for _, unit in ipairs( { { 1e9, "B" }, { 1e6, "M" }, { 1e3, "K" } } ) do
		if value >= unit[1] then
			local scaled = value / unit[1]
			local decimals = scaled >= 100 and 0 or scaled >= 10 and 1 or 2
			local factor = 10 ^ decimals
			return ("%." .. decimals .. "f%s"):format( math.floor( scaled * factor ) / factor, unit[2] )
		end
	end
	return FormatFull( value )
end

-- "2026-12-15T07:12:00" -> "2026-12-15 07:12", in the game server's time as the API gives it
local function FormatDate( text )
	local day, time = tostring( text or "" ):match( "^(%d+%-%d+%-%d+)T(%d+:%d+)" )
	return day and (day .. " " .. time) or "?"
end

-- JSON numbers may come as floats, which would go into a query as "19174.0"
local function Integer( value )
	value = tonumber( value )
	return value and math.floor( value ) or nil
end

local function NameKey( name )
	return (tostring( name ):lower():gsub( "%s+", " " ):gsub( "^ ", "" ):gsub( " $", "" ))
end

---------------------------------------------------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------------------------------------------------

local function SetText( id, text )
	if shownText[id] ~= text then
		shownText[id] = text
		elements[id]:SetText( text )
	end
end

local function ShowCurrency()
	for _, currency in ipairs( CURRENCIES ) do
		window:SetClass( "currency_" .. currency:lower(), db.currency == currency )
	end
end

local function ShowPeriod()
	for _, period in ipairs( PERIODS ) do
		window:SetClass( "period_" .. period, db.period == period )
	end
end

local function ShowMessage( text )
	window:SetClass( "message", true )
	SetText( "status", text )
	window:Show()
end

local function ShowItem( item )
	local text = item.name or ("Item " .. tostring( item.id ))
	if (item.age or 0) > 0 then
		text = text .. " +" .. item.age
	end
	if (item.mix or 0) > 0 then
		text = text .. " (" .. (item.mixName or ("mix " .. item.mix)) .. ")"
	end
	local sockets = item.sockets or {}
	for _, socket in ipairs( { { sockets.type, sockets.gem }, { sockets.extendedType, sockets.extendedGem } } ) do
		if (socket[1] or 0) > 0 then
			text = text .. " [" .. (SOCKET_NAMES[socket[1]] or "socket") .. ((socket[2] or 0) > 0 and " + gem" or "") .. "]"
		end
	end
	SetText( "item", text )
end

local function ShowResult( result )
	local currency = CURRENCY_NAMES[result.currency]
	SetText( "median", "Median: " .. FormatFull( result.median ) .. " " .. currency )
	SetText( "stats", ("Min %s   Max %s   %s sold"):format( FormatShort( result.min ), FormatShort( result.max ), FormatFull( result.count ) ) )

	for i, row in ipairs( rows ) do
		local sale = result.sales[i]
		row.element:SetShown( sale ~= nil )
		if sale then
			row.date:SetText( FormatDate( sale.date ) )
			row.price:SetText( FormatFull( sale.price ) .. " " .. currency )
		end
	end

	window:SetClass( "message", false )
	window:Show()
end

---------------------------------------------------------------------------------------------------------------------
-- Web API
---------------------------------------------------------------------------------------------------------------------

-- onData runs for an HTTP 200 answer that doesn't say it failed: get_all's has no "success" at all. Anything else ends
-- the lookup with a message
local function ApiGet( path, query, onData )
	local sent = request

	local function Fail( text )
		if sent == request then
			ShowMessage( text )
		end
	end

	if not (C_WebAPI and C_WebAPI.Get) then
		Fail( "This client has no web API for AddOns" )
		return
	end

	local id, refusal = C_WebAPI.Get( path, query, function( data, status, errorMessage )
		if sent ~= request then
			return
		end

		local message = type( data ) == "table" and type( data.message ) == "string" and data.message or nil
		if status == 200 and type( data ) == "table" and data.success ~= false then
			onData( data )
		elseif status == 401 or status == 403 then
			Fail( "The web API refused access" .. (message and (": " .. message) or "") .. ". The account needs a character at level 152 or higher" )
		else
			Fail( message or errorMessage or ("The web API answered " .. tostring( status )) )
		end
	end )

	if not id then
		Fail( "The request wasn't sent: " .. tostring( refusal or "unknown reason" ) )
	end
end

local function ParseChart( data, currency )
	local history = type( data.history ) == "table" and data.history or {}
	local result = {
		currency = currency,
		min = tonumber( history.min ) or 0,
		median = tonumber( history.median ) or 0,
		max = tonumber( history.max ) or 0,
		count = tonumber( history.salesCount ) or 0,
		sales = {},
	}
	for _, sale in ipairs( type( data.data ) == "table" and data.data or {} ) do
		if #result.sales == SALES_SHOWN then
			break
		end
		if type( sale ) == "table" and tonumber( sale.price ) then
			result.sales[#result.sales + 1] = { date = sale.soldDate, price = tonumber( sale.price ) }
		end
	end
	return result
end

local function FetchChart( item, currency, onResult )
	local sockets = item.sockets or {}
	local query = {
		league = db.league,
		itemID = item.id,
		itemAge = item.age or 0,
		itemMix = item.mix or 0,
		itemSocketType = sockets.type or 0,
		itemSocketItemID = sockets.gem or 0,
		itemExtendedSocketType = sockets.extendedType or 0,
		itemExtendedSocketItemID = sockets.extendedGem or 0,
		period = db.period,
		currency = currency,
	}
	local key = table.concat( { query.league, query.itemID, query.itemAge, query.itemMix, query.itemSocketType, query.itemSocketItemID,
		query.itemExtendedSocketType, query.itemExtendedSocketItemID, query.period, currency }, ":" )

	local now = GetTime()
	for cached, entry in pairs( cache ) do
		if now - entry.time >= CACHE_SECONDS then
			cache[cached] = nil
		end
	end
	if cache[key] then
		onResult( cache[key].result )
		return
	end

	ApiGet( "api/marketplace/price_chart", query, function( data )
		local result = ParseChart( data, currency )
		cache[key] = { time = GetTime(), result = result }
		onResult( result )
	end )
end

-- Gold and coins can't be mixed: each has its tab
local function FetchPrices( item )
	local currency = db.currency
	FetchChart( item, currency, function( result )
		if result.count > 0 then
			ShowResult( result )
		else
			ShowMessage( "No sales for " .. CURRENCY_NAMES[currency] .. " in this period" )
		end
	end )
end

-- The itemID behind a name, from the shops' current listings. Remembered, so it is found later without a listing
local function FindItem( name, onFound )
	local wanted = NameKey( name )
	local known = db.items[wanted]
	if known then
		onFound( known.id, known.name )
		return
	end

	local suggestions, suggested = {}, {}

	local function SearchPage( page )
		ApiGet( "api/marketplace/get_all", { itemName = name, league = db.league, page = page }, function( data )
			local skin
			for _, listing in ipairs( type( data.items ) == "table" and data.items or {} ) do
				local id = type( listing ) == "table" and Integer( listing.itemID ) or 0
				if id > 0 and type( listing.itemName ) == "string" then
					local key = NameKey( listing.itemName )
					if key == wanted then
						-- A copy turned into a skin may not be the item itself: only when there is no other
						if tonumber( listing.isSkin ) == 1 then
							skin = skin or { id = id, name = listing.itemName }
						else
							db.items[wanted] = { id = id, name = listing.itemName }
							onFound( id, listing.itemName )
							return
						end
					elseif not suggested[key] then
						suggested[key] = true
						suggestions[#suggestions + 1] = listing.itemName
					end
				end
			end

			if (tonumber( data.remainingPages ) or 0) > 0 and page < SEARCH_PAGES then
				SearchPage( page + 1 )
			elseif skin then
				onFound( skin.id, skin.name )
			elseif #suggestions > 0 then
				table.sort( suggestions )
				print( "Price Check: did you mean: " .. table.concat( suggestions, ", ", 1, math.min( #suggestions, SUGGESTIONS ) ) )
				ShowMessage( "No exact match. Similar names are in the chat" )
			else
				ShowMessage( "Not found. An item can only be found by name while a shop lists it" )
			end
		end )
	end

	SearchPage( 1 )
end

-- item: { id or name, age, mix, mixName, sockets = { type, gem, extendedType, extendedGem } }
function ns.Lookup( item )
	if not window then
		return
	end

	request = request + 1
	current = item
	ShowItem( item )
	ShowMessage( "Loading..." )

	if item.id then
		FetchPrices( item )
	else
		FindItem( item.name, function( id, name )
			item.id, item.name = id, name
			ShowItem( item )
			FetchPrices( item )
		end )
	end
end

---------------------------------------------------------------------------------------------------------------------
-- Hotkey: Ctrl + D looks up the item whose tooltip is on show
---------------------------------------------------------------------------------------------------------------------

local hovered                     -- the item tooltip last built: { tooltip, data }
local hotkeyProblem               -- why the hotkey can't work, if it can't

-- The first of these fields, in the item's data or one table further down. Names in lower case
local function Field( data, names )
	for _, name in ipairs( names ) do
		for key, value in pairs( data ) do
			if type( key ) == "string" and key:lower() == name and value ~= nil then
				return value
			end
		end
	end
	for _, member in pairs( data ) do
		if type( member ) == "table" then
			for _, name in ipairs( names ) do
				for key, value in pairs( member ) do
					if type( key ) == "string" and key:lower() == name then
						return value
					end
				end
			end
		end
	end
end

local function SocketType( value )
	for i, name in ipairs( SOCKET_NAMES ) do
		if type( value ) == "string" and value:lower() == name:lower() then
			return i
		end
	end
	return Integer( value )
end

-- Either the Market's fields, or a list of { type, gemId } with the main socket first, as in the API's profiles
local function SocketsFromTooltip( data )
	local list = Field( data, { "sockets" } )
	if type( list ) == "table" and type( list[1] ) == "table" then
		local main, extended = list[1], type( list[2] ) == "table" and list[2] or {}
		return {
			type = SocketType( main.type ), gem = Integer( main.gemId ),
			extendedType = SocketType( extended.type ), extendedGem = Integer( extended.gemId ),
		}
	end
	return {
		type = SocketType( Field( data, { "itemsockettype", "sockettype" } ) ),
		gem = Integer( Field( data, { "itemsocketitemid", "socketitemid" } ) ),
		extendedType = SocketType( Field( data, { "itemextendedsockettype", "extendedsockettype" } ) ),
		extendedGem = Integer( Field( data, { "itemextendedsocketitemid", "extendedsocketitemid" } ) ),
	}
end

-- Whether an inventory entry can be the tooltip's item: the same id, and nothing else they both tell differs
local function IsSameCopy( entry, data )
	if type( entry ) ~= "table" or (entry.id or entry.itemID) ~= data.id then
		return false
	end
	for key, value in pairs( data ) do
		local other = entry[key]
		if key ~= "type" and key ~= "location" and type( value ) ~= "table" and other ~= nil and other ~= value then
			return false
		end
	end
	return true
end

-- A tooltip only tells which item it is and where: { id, code, location = "EQUIPPED", slot = "ARMOR" }. The copy itself,
-- with its aging and sockets, is in the inventory. nil when it can't be told which copy it is
local function FindCopy( data )
	if not C_Inventory then
		return nil
	end
	if data.location == "EQUIPPED" then
		local ok, copy = pcall( C_Inventory.GetEquippedItem, data.slot )
		return ok and type( copy ) == "table" and copy or nil
	end

	local ok, items = pcall( C_Inventory.GetItems, data.bag or data.location )
	local found
	for _, entry in pairs( ok and type( items ) == "table" and items or {} ) do
		if IsSameCopy( entry, data ) then
			if found then
				return nil
			end
			found = entry
		end
	end
	return found
end

-- The fields' names are guesses from the web API and World of Warcraft's: /pc debug copies the ones the game really gives
local function ItemFromTooltip( data )
	local id = Integer( data.itemID or data.id )
	local name = type( data.name ) == "string" and data.name or nil
	if not name and id and C_Item and C_Item.GetItemInfo then
		local ok, info = pcall( C_Item.GetItemInfo, id )
		if ok then
			info = type( info ) == "table" and (info.name or info.itemName) or info
			name = type( info ) == "string" and info or nil
		end
	end

	local copy = FindCopy( data )
	if copy then
		data = copy
	elseif name then
		print( "Price Check: this copy's aging and sockets couldn't be read, so the price is a plain one's" )
	end

	local age = Integer( Field( data, { "itemage", "age", "aging", "agelevel" } ) )
	if name then
		local base, aging = name:match( "^(.-)%s*%+(%d+)$" )
		if base and base ~= "" then
			name, age = base, age or tonumber( aging )
		end
	end
	if not id and not name then
		return nil
	end
	local mixName = Field( data, { "mixname" } )
	return {
		-- By name when there is one, as /pc does: the tooltip's id found no sales for an item that /pc finds
		id = not name and id or nil,
		name = name,
		age = age,
		mix = Integer( Field( data, { "itemmix", "mix", "mixid" } ) ),
		mixName = type( mixName ) == "string" and mixName ~= "" and mixName or nil,
		sockets = SocketsFromTooltip( data ),
	}
end

-- As text, for SavedVariables
local function Describe( value, depth )
	if type( value ) ~= "table" or depth == 0 then
		return tostring( value )
	end
	local parts = {}
	for key, member in pairs( value ) do
		if type( member ) ~= "function" then
			parts[#parts + 1] = tostring( key ) .. "=" .. Describe( member, depth - 1 )
		end
	end
	table.sort( parts )
	return "{ " .. table.concat( parts, ", " ) .. " }"
end

-- What a function of the game answers, or its error
local function Answer( namespace, name, ... )
	if not (namespace and namespace[name]) then
		return "missing"
	end
	local answer = { pcall( namespace[name], ... ) }
	return Describe( answer, 5 ):sub( 1, 4000 )
end

local function RecordDebug()
	local data = hovered and hovered.data
	local id = data and (data.itemID or data.id)
	db.debug = {
		problem = hotkeyProblem,
		item = data and Describe( data, 5 ) or "no item tooltip seen",
		info = Answer( C_Item, "GetItemInfo", id ),
		link = Answer( C_Item, "GetItemLink", id ),
		tooltip = Answer( C_Item, "GetItemTooltip", id ),
		equipped = data and Answer( C_Inventory, "GetEquippedItem", data.slot ),
		inventory = data and Answer( C_Inventory, "GetItems", data.bag or data.location ),
		bags = Answer( C_Inventory, "GetBagInfo" ),
		stats = Answer( C_Item, "GetItemStats", id ),
	}
end

local function LookupHovered()
	local tooltip = hovered and hovered.tooltip
	if type( tooltip ) == "table" and tooltip.IsShown and not tooltip:IsShown() then
		hovered = nil
	end
	if not hovered then
		print( "Price Check: point at an item, then press Ctrl + D" )
		return
	end

	RecordDebug()
	local item = ItemFromTooltip( hovered.data )
	if item then
		ns.Lookup( item )
	else
		print( "Price Check: the game didn't say which item this is. Type /pc debug" )
	end
end

local function SetupHotkey()
	local types = Enum and Enum.TooltipDataType
	if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and type( types ) == "table" and types.Item) then
		hotkeyProblem = "no item tooltips for AddOns"
		return
	end
	-- Every type, so that a tooltip reused for something else forgets its item
	for _, kind in pairs( types ) do
		TooltipDataProcessor.AddTooltipPostCall( kind, function( tooltip, data )
			hovered = kind == types.Item and type( data ) == "table" and { tooltip = tooltip, data = data } or nil
		end )
	end

	local keys = CreateFrame( "Frame" )
	keys:SetPropagateKeyboardInput( true )    -- before anything else: the game must keep getting its keys
	keys:SetScript( "OnKeyDown", function( self, key )
		if tostring( key ):upper() == "D" and IsControlKeyDown() and not (C_Input and C_Input.IsTextInputActive and C_Input.IsTextInputActive()) then
			LookupHovered()
		end
	end )
	keys:EnableKeyboard( true )
end

local function CopyDebug()
	if hovered or not db.debug then
		RecordDebug()
	end
	local copied = C_Clipboard and C_Clipboard.SetText and pcall( C_Clipboard.SetText, Describe( db.debug, 1 ) )
	print( "Price Check: item: " .. db.debug.item:sub( 1, 300 ) )
	print( "Price Check: " .. (copied and "the details were sent to the clipboard. " or "") .. "/reload saves them too" )
end

---------------------------------------------------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------------------------------------------------

local function CreateWindow()
	local loaded = C_UI.LoadWindow( "pricecheck.uiml", "pricecheck.uiss" )
	for _, id in ipairs( { "item", "median", "stats", "status" } ) do
		elements[id] = loaded:GetElement( id )
	end

	rowsList = loaded:GetElement( "rows" )
	rowTemplate = loaded:GetElement( "row_template" )
	for i = 1, SALES_SHOWN do
		local row = rowTemplate:Clone()
		rowsList:AddElement( row )
		rows[i] = { element = row, date = row:GetElement( "date" ), price = row:GetElement( "price" ) }
	end

	for _, period in ipairs( PERIODS ) do
		loaded:GetElement( period ):SetScript( "OnClick", function()
			db.period = period
			ShowPeriod()
			if current then
				ns.Lookup( current )
			end
		end )
	end
	for _, currency in ipairs( CURRENCIES ) do
		loaded:GetElement( currency:lower() ):SetScript( "OnClick", function()
			db.currency = currency
			ShowCurrency()
			if current then
				ns.Lookup( current )
			end
		end )
	end
	loaded:GetElement( "close" ):SetScript( "OnClick", function()
		window:Hide()
	end )

	loaded:SetDragArea( loaded:GetElement( "title" ) )
	loaded:SetScript( "OnDragStop", function()
		db.x, db.y = window:GetPosition()
	end )
	if db.x and db.y then
		loaded:SetPosition( db.x, db.y )
	end

	window = loaded
	ShowCurrency()
	ShowPeriod()
	SetText( "status", "Type /pc and an item's name" )
end

SLASH_PRICECHECK1 = "/pricecheck"
SLASH_PRICECHECK2 = "/pc"
SlashCmdList.PRICECHECK = function( message )
	local text = message:match( "^%s*(.-)%s*$" )
	local command = text:lower()

	if not window then
		print( "Price Check: the layout didn't load" )
	elseif command == "" then
		print( "Price Check: /pc <item name> | <item name> +<aging> | show | hide | debug. Or Ctrl + D over an item" )
	elseif command == "show" then
		window:Show()
	elseif command == "hide" then
		window:Hide()
	elseif command == "debug" then
		CopyDebug()
	else
		local name, age = text:match( "^(.-)%s*%+(%d+)$" )
		name, age = name or text, tonumber( age or 0 )
		if name == "" or age > MAX_AGE then
			print( "Price Check: the aging goes after the name, from +0 to +" .. MAX_AGE )
			return
		end
		ns.Lookup( { name = name, age = age } )
	end
end

local events = CreateFrame( "Frame" )
events:RegisterEvent( "ADDON_LOADED" )
events:SetScript( "OnEvent", function( self, event, ... )
	if event == "ADDON_LOADED" and ... == addonName then
		PriceCheckDB = PriceCheckDB or {}
		db = PriceCheckDB
		for key, value in pairs( DEFAULTS ) do
			if db[key] == nil then
				db[key] = value
			end
		end
		db.items = type( db.items ) == "table" and db.items or {}    -- name in lower case -> { id, name }

		local ok, problem = pcall( CreateWindow )
		if not ok then
			window = nil
			print( "Price Check: the layout couldn't be loaded: " .. tostring( problem ) )
			return
		end

		ok, problem = pcall( SetupHotkey )
		if not ok then
			hotkeyProblem = tostring( problem )
		end
		if hotkeyProblem then
			print( "Price Check: Ctrl + D is off: " .. hotkeyProblem )
		end
	end
end )
