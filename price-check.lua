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
local PRISMATIC = 6               -- the socket that takes a gem of any color; the others take their own
local GEM_SHAPES = { "triangular", "square", "pentagonal" }    -- by level, 1 to 3
local GEM_BONUS = { "+3", "+9", "+15" }
local STRATA = { "FULLSCREEN_DIALOG", "DIALOG", "HIGH" }    -- the first one the game takes: over its windows, such as a shop
local ROWS = { "row_age", "row_mix", "row_socket", "row_socket_gem", "row_extended", "row_extended_gem" }
local ROWS_TOP, ROW_HEIGHT = 100, 22    -- the rows of choices, in the window
local BODY_HEIGHT = 148           -- the window's height under them
local WINDOW_WIDTH = 300          -- as in the layout
local HUD_GAP = 4                 -- kept clear above the game's own parts
local MAX_LIFT = 120              -- a part that would raise the window more than this is beside the item, not under it
local CHAT_LINE = 16              -- the height of a line in the chat, as that of an item linked there
local CURSOR_GAP = 165            -- from the mouse to the window: half of an item's tooltip, which opens centered on it
local CHAT_LINES = 100            -- the newest chat lines searched for an item linked there
local ADJUST_DELAY = 0.4          -- seconds without a click before the new choice is looked up

local db, window, rowsList, rowTemplate, mixList, mixTemplate
local windowHeight = 336          -- as in the layout, with every row; then set by LayoutRows
local mixesOpen = false
local mixes = {}                  -- category -> { { id, name } }, by name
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

local function CloseMixes()
	if mixesOpen then
		mixesOpen = false
		window:SetClass( "mixing", false )
	end
end

-- The API's mix category of an item code, such as DA126. Costumes (DC) mix as armors do. nil for what can't be mixed
local function MixCategory( code )
	code = tostring( code or "" ):lower()
	if code:sub( 1, 1 ) == "w" then
		return 1
	elseif code:sub( 1, 3 ) == "oa2" then
		return 5
	end
	return ({ da = 2, dc = 2, ds = 3, om = 4, dg = 6, db = 7, oa = 8, ["or"] = 9, os = 10 })[code:sub( 1, 2 )]
end

-- Whether an item can have an aging, a mix and sockets, by its code: a row of no use is hidden. An unknown code hides none
local AGED_KINDS = { da = true, dc = true, ds = true, db = true, dg = true, om = true }

local function Abilities( item )
	local code = tostring( item.code or "" ):lower()
	if code == "" then
		return true, true, true
	end
	local category = MixCategory( code )
	local gear = code:find( "^[wdo]" ) ~= nil or item.wearable == true
	local ages = code:find( "^w" ) ~= nil or code:find( "^oa2" ) ~= nil or AGED_KINDS[code:sub( 1, 2 )] == true
	if not code:find( "^[wdo]" ) then
		ages = gear    -- a kind of gear not known here, such as a mount's
	end
	return ages, category ~= nil and not (mixes[category] and #mixes[category] == 0), gear
end

-- Shows the rows an item can use, one under the other, and fits the window to them
local function LayoutRows( item )
	local ages, mixed, socketed = Abilities( item )
	local sockets = item.sockets or {}
	local shown = {
		row_age = ages or (item.age or 0) > 0,
		row_mix = mixed or (item.mix or 0) > 0 or item.mixName ~= nil or item.mixLines ~= nil,
		row_socket = socketed or (sockets.type or 0) > 0 or (sockets.extendedType or 0) > 0,
	}
	shown.row_extended = shown.row_socket
	shown.row_socket_gem = sockets.type == PRISMATIC and (sockets.level or 0) > 0
	shown.row_extended_gem = sockets.extendedType == PRISMATIC and (sockets.extendedLevel or 0) > 0

	local top = ROWS_TOP
	for _, id in ipairs( ROWS ) do
		elements[id]:SetShown( shown[id] )
		if shown[id] then
			elements[id]:SetStyle( ("top: %dpx"):format( top ) )
			top = top + ROW_HEIGHT
			if id == "row_mix" then
				mixList:SetStyle( ("top: %dpx; height: %dpx"):format( top - 1, -top - 4 ) )
			end
		end
	end
	for _, id in ipairs( { "body", "status" } ) do
		elements[id]:SetStyle( ("top: %dpx; height: %dpx"):format( top + 2, -top - 7 ) )
	end
	windowHeight = top + BODY_HEIGHT
	window:SetStyle( ("height: %dpx"):format( windowHeight ) )
end

-- The rows to choose the aging, mix and sockets in
local function ShowOptions( item )
	LayoutRows( item )
	SetText( "age_value", "+" .. (item.age or 0) )
	SetText( "mix_value", item.mixName or (item.mix or 0) > 0 and ("Mix " .. item.mix) or item.mixLines and "Mixed - click to choose" or "None - click to choose" )
	local sockets = item.sockets or {}
	for _, row in ipairs( {
		{ "socket", sockets.type, sockets.level, sockets.gem, sockets.color },
		{ "extended", sockets.extendedType, sockets.extendedLevel, sockets.extendedGem, sockets.extendedColor },
	} ) do
		local kind = row[2] or 0
		for i = 0, #SOCKET_NAMES do
			elements[row[1] .. "_type" .. i]:SetClass( "active", kind == i )
		end
		for level = 0, #GEM_BONUS do
			-- A gem that isn't in the API's list has no level: then none is lit, not even "empty"
			local chosen = row[3] or (row[4] or 0) == 0 and 0 or nil
			elements[row[1] .. level]:SetClass( "active", kind > 0 and chosen == level )
		end
		for i = 1, PRISMATIC - 1 do
			elements[row[1] .. "_gem" .. i]:SetClass( "active", row[5] == i )
		end
	end
end

local function ShowItem( item )
	ShowOptions( item )
	local text = item.name or ("Item " .. tostring( item.id ))
	if (item.age or 0) > 0 then
		text = text .. " +" .. item.age
	end
	if (item.mix or 0) > 0 or item.mixName then
		text = text .. " (" .. (item.mixName or ("mix " .. item.mix)) .. ")"
	elseif item.mixLines then
		text = text .. " (mixed)"
	end
	if item.unread then
		text = text .. " (" .. item.unread .. " not read)"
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
-- onMissing (optional) runs in place of the message when no listing has exactly this name
local function FindItem( name, onFound, onMissing )
	local wanted = NameKey( name )
	local known = db.items[wanted]
	if known then
		onFound( known.id, known.name, known.code )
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
					local code = tostring( listing.itemImg ):match( "(%w+)%.png" )
					if key == wanted then
						-- A copy turned into a skin may not be the item itself: only when there is no other
						if tonumber( listing.isSkin ) == 1 then
							skin = skin or { id = id, name = listing.itemName, code = code }
						else
							db.items[wanted] = { id = id, name = listing.itemName, code = code }
							onFound( id, listing.itemName, code )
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
				onFound( skin.id, skin.name, skin.code )
			elseif onMissing then
				onMissing()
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

-- The names in item.sockets, for the main socket and the extended one
local SOCKET_FIELDS = {
	socket = { type = "type", gem = "gem", level = "level", color = "color" },
	extended = { type = "extendedType", gem = "extendedGem", level = "extendedLevel", color = "extendedColor" },
}
local gems                        -- socket type -> level -> the gem's id

local function WithGems( onGems )
	if gems then
		onGems()
		return
	end
	ApiGet( "api/items/gems", {}, function( data )
		local found = {}
		for _, gem in ipairs( type( data.results ) == "table" and data.results or {} ) do
			local name = tostring( gem.name ):lower()
			for kind, color in ipairs( SOCKET_NAMES ) do
				for level, shape in ipairs( GEM_SHAPES ) do
					if name:find( color:lower(), 1, true ) and name:find( shape, 1, true ) then
						found[kind] = found[kind] or {}
						found[kind][level] = Integer( gem.id )
					end
				end
			end
		end
		if next( found ) then
			gems = found
			onGems()
		else
			ShowMessage( "The web API gave no list of gems" )
		end
	end )
end

local function WithMixes( item, onMixes )
	local category = MixCategory( item.code )
	if not category then
		ShowMessage( "The mixes of this kind of item aren't known" .. (item.code and (" (" .. item.code .. ")") or "") )
	elseif mixes[category] then
		onMixes( mixes[category] )
	else
		ApiGet( "api.asp", { action = "mixes", league = db.league, category = category, simple = 1 }, function( data )
			local list = {}
			for _, mix in ipairs( type( data.mixes ) == "table" and data.mixes or {} ) do
				if Integer( mix.id ) and type( mix.name ) == "string" then
					list[#list + 1] = { id = Integer( mix.id ), name = mix.name }
				end
			end
			table.sort( list, function( a, b )
				return a.name == b.name and a.id < b.id or a.name < b.name
			end )
			mixes[category] = list
			if #list == 0 then
				LayoutRows( item )
			end
			onMixes( list )
		end )
	end
end

-- The mix that an item's texts name, or whose id is among its numbers. The second value is a text that fits several mixes
local function MatchMix( list, texts, ids )
	for _, text in ipairs( texts ) do
		for _, mix in ipairs( list ) do
			if NameKey( mix.name ) == NameKey( text ) then
				return mix
			end
		end
	end

	-- The name with something around it, such as an icon's code; the longest, as one name can be a part of another
	local best
	for _, text in ipairs( texts ) do
		for _, mix in ipairs( list ) do
			if NameKey( text ):find( NameKey( mix.name ), 1, true ) and (not best or #mix.name > #best.name) then
				best = mix
			end
		end
	end
	if best then
		return best
	end

	for _, id in ipairs( ids ) do
		for _, mix in ipairs( list ) do
			if mix.id == id then
				return mix
			end
		end
	end

	-- "Sol Finesse Mix" where the web API has "Sol Finesse Mix #2"
	for _, text in ipairs( texts ) do
		local key, only, count = NameKey( text ), nil, 0
		if key:find( "mix", 1, true ) and #key > 5 then
			for _, mix in ipairs( list ) do
				if NameKey( mix.name ):sub( 1, #key ) == key then
					only, count = mix, count + 1
				end
			end
		end
		if count == 1 then
			return only
		elseif count > 1 then
			return nil, text
		end
	end
end

-- The mix's id from its name, or the other way round. For an item only known to be mixed, the mix named in its tooltip
local function ResolveMix( item, onDone )
	if item.mixLines then
		WithMixes( item, function( list )
			local mix, several = MatchMix( list, item.mixLines, item.mixIDs or {} )
			if mix then
				item.mix, item.mixName, item.mixLines = mix.id, mix.name, nil
				onDone()
			elseif several then
				ShowMessage( "There is more than one " .. several .. ". Choose it from the list" )
			else
				ShowMessage( "This item is mixed, but its mix couldn't be read. Choose it from the list" )
			end
		end )
		return
	end

	local mix = item.mix or 0
	if (mix > 0) == (item.mixName ~= nil) or mix > 0 and not MixCategory( item.code ) then
		onDone()
		return
	end
	WithMixes( item, function( list )
		for _, entry in ipairs( list ) do
			if mix == entry.id or mix == 0 and NameKey( entry.name ) == NameKey( item.mixName ) then
				item.mix, item.mixName = entry.id, entry.name
				onDone()
				return
			end
		end
		if mix > 0 then
			onDone()
		else
			ShowMessage( "Unknown mix: " .. item.mixName .. ". Choose it from the list" )
		end
	end )
end

-- The gems' ids from the levels chosen, or the levels from the ids an item came with
local function ResolveSockets( item, onDone )
	local sockets = item.sockets or {}
	if (sockets.gem or 0) == 0 and (sockets.level or 0) == 0 and (sockets.extendedGem or 0) == 0 and (sockets.extendedLevel or 0) == 0 then
		onDone()
		return
	end
	WithGems( function()
		for _, fields in pairs( SOCKET_FIELDS ) do
			local kind, gem, level = sockets[fields.type] or 0, sockets[fields.gem] or 0, sockets[fields.level] or 0
			if level > 0 then
				local color = kind == PRISMATIC and (sockets[fields.color] or 1) or kind
				gem = gems[color] and gems[color][level]
				if not gem then
					ShowMessage( "The web API doesn't list this gem" )
					return
				end
				sockets[fields.gem], sockets[fields.color] = gem, color
			elseif gem > 0 then
				sockets[fields.level] = nil
				for color, levels in pairs( gems ) do
					for i, id in pairs( levels ) do
						if id == gem then
							sockets[fields.level], sockets[fields.color] = i, color
						end
					end
				end
			end
		end
		onDone()
	end )
end

-- base: the name to look for when no item has the whole one: a "+2" may be a part of it or an aging
-- item: { id or name, base, code, age, mix, mixName, sockets = { the names in SOCKET_FIELDS } }
function ns.Lookup( item )
	if not window then
		return
	end

	request = request + 1
	current = item
	CloseMixes()
	ShowItem( item )
	ShowMessage( "Loading..." )
	pcall( function() window:Raise() end )    -- over a window of the game opened since

	local function Resolve()
		ResolveSockets( item, function()
			ShowItem( item )
			ResolveMix( item, function()
				ShowItem( item )
				FetchPrices( item )
			end )
		end )
	end

	if item.id then
		Resolve()
	else
		local function Found( id, name, code )
			item.id, item.name, item.code, item.base = id, name, item.code or code, nil
			Resolve()
		end
		local base = item.base
		FindItem( item.name, Found, base and function()
			print( ("Price Check: no shop lists \"%s\", so this is \"%s\""):format( item.name, base ) )
			item.name, item.base = base, nil
			ShowItem( item )
			FindItem( base, Found )
		end )
	end
end

-- After a change to the item on show. Waits for more clicks before asking the server
local function Adjusted()
	current.unread = nil
	request = request + 1
	CloseMixes()
	ShowItem( current )
	ShowMessage( "Loading..." )

	local sent = request
	local function Look()
		if sent == request then
			ns.Lookup( current )
		end
	end
	if C_Timer.After then
		C_Timer.After( ADJUST_DELAY, Look )
	else
		Look()
	end
end

-- A mixed item can't be aged, so each choice clears the other
local function SetMix( mix )
	current.mix, current.mixName, current.mixLines = mix and mix.id or 0, mix and mix.name or nil, nil
	if mix then
		current.age = 0
	end
	Adjusted()
end

local function StepAge( step )
	if not current then
		return
	end
	current.age = math.max( 0, math.min( MAX_AGE, (current.age or 0) + step ) )
	if current.age > 0 then
		current.mix, current.mixName, current.mixLines = 0, nil, nil
	end
	Adjusted()
end

local mixRows = {}                -- the list's rows, reused: { element, name, mix }

local function ToggleMixes()
	if not current then
		return
	elseif mixesOpen then
		CloseMixes()
		LayoutRows( current )
		return
	end
	WithMixes( current, function( list )
		for i = 0, math.max( #list, #mixRows ) do
			local row = mixRows[i]
			if not row then
				local element = mixTemplate:Clone()
				mixList:AddElement( element )
				row = { element = element, name = element:GetElement( "mix_name" ) }
				element:SetScript( "OnClick", function() SetMix( row.mix ) end )
				mixRows[i] = row
			end
			row.mix = list[i]
			row.element:SetShown( i <= #list )
			row.name:SetText( list[i] and list[i].name or "None" )
			row.element:SetClass( "active", (list[i] and list[i].id or 0) == (current.mix or 0) )
		end
		mixesOpen = true
		window:SetClass( "mixing", true )
		-- SetShown may outweigh the style sheet, which hides these too
		for i = 3, #ROWS do
			elements[ROWS[i]]:SetShown( false )
		end
	end )
end

-- fields: one of SOCKET_FIELDS. A prismatic socket starts with the color of gem that was there
local function SetSocket( fields, kind )
	if not current then
		return
	end
	local sockets = current.sockets or {}
	current.sockets = sockets
	sockets[fields.type], sockets[fields.gem] = kind, 0
	if kind == 0 then
		sockets[fields.level] = 0
	end
	if kind ~= PRISMATIC then
		sockets[fields.color] = kind
	elseif not sockets[fields.color] or sockets[fields.color] == 0 then
		sockets[fields.color] = 1
	end
	Adjusted()
end

local function SetGem( fields, level )
	local sockets = current and current.sockets
	if not sockets or (sockets[fields.type] or 0) == 0 then
		print( "Price Check: choose the socket's color first" )
		return
	end
	sockets[fields.gem], sockets[fields.level] = 0, level
	Adjusted()
end

local function SetGemColor( fields, color )
	local sockets = current and current.sockets
	if sockets and sockets[fields.type] == PRISMATIC then
		sockets[fields.gem], sockets[fields.color] = 0, color
		Adjusted()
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

-- Whether the item's data marks it as mixed without telling the mix: mixed = true, kind = "MIX" and the like
local MIXED_FLAGS = { mix = true, mixed = true, ismix = true, ismixed = true, hasmix = true, itemmix = true }

local function IsMarkedMixed( data, depth )
	for key, value in pairs( data ) do
		local text = type( value ) == "string" and value:lower() or nil
		if value == true and type( key ) == "string" and MIXED_FLAGS[key:lower()] or text == "mix" or text == "mixed" then
			return true
		elseif type( value ) == "table" and depth > 1 and IsMarkedMixed( value, depth - 1 ) then
			return true
		end
	end
	return false
end

local function SocketType( value )
	for i, name in ipairs( SOCKET_NAMES ) do
		if type( value ) == "string" and value:lower() == name:lower() then
			return i
		end
	end
	return Integer( value )
end

-- GetItemStats' list, { { type = "TOPAZ", itemID = the gem's } } with the main socket first, or the Market's fields
local function SocketsFromTooltip( data )
	local list = Field( data, { "sockets" } )
	if type( list ) == "table" and (type( list[1] ) == "table" or type( list[2] ) == "table") then
		local main, extended = type( list[1] ) == "table" and list[1] or {}, type( list[2] ) == "table" and list[2] or {}
		return {
			type = SocketType( main.type ), gem = Integer( main.itemID or main.gemId ),
			extendedType = SocketType( extended.type ), extendedGem = Integer( extended.itemID or extended.gemId ),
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

-- A C_Item function's answer about one copy, by its place: GetItemStats( "BAG", 4 ). nil when the game refuses
local function AskCopy( name, data, copy )
	local index = data.index or copy and copy.index or data.slot
	if not (C_Item and C_Item[name] and data.location and index) then
		return nil
	end
	local ok, answer, more = pcall( C_Item[name], data.location, index, data.link )
	if ok and type( answer ) == "table" then
		return answer, more
	end
end

-- The lines of a copy's tooltip. GetItemTooltip answers them twice: as a table, which leaves the mix out, and as one text
-- that has it in a line of its own, under the item's kind
local function TooltipTexts( data, copy )
	local texts = {}
	local lines, whole = AskCopy( "GetItemTooltip", data, copy )
	for line in (type( whole ) == "string" and whole or ""):gmatch( "[^\r\n]+" ) do
		texts[#texts + 1] = line
	end
	for _, line in ipairs( lines or {} ) do
		if type( line ) == "table" and type( line.left ) == "string" and line.left ~= "" then
			texts[#texts + 1] = line.left
		end
	end
	return texts
end

-- Runs onLine with the newest lines of the chat's tab on show: { lineID, event, text, spans = { { kind = "TEXT", text } } }
local function EachChatLine( onLine )
	if not (C_ChatInfo and C_ChatInfo.GetShownTab and C_ChatInfo.GetNumMessages and C_ChatInfo.GetMessageInfo) then
		return
	end
	local known, tab = pcall( C_ChatInfo.GetShownTab )
	local ok, count = pcall( C_ChatInfo.GetNumMessages, tab )
	count = known and ok and Integer( count ) or 0

	local function Line( i )
		local answered, info = pcall( C_ChatInfo.GetMessageInfo, tab, i )
		return answered and type( info ) == "table" and Integer( info.lineID ) and info or nil
	end
	local first, last = Line( 1 ), Line( count )
	local newestFirst = first and last and first.lineID > last.lineID
	for i = 1, math.min( count, CHAT_LINES ) do
		local info = Line( newestFirst and i or count + 1 - i )
		if info then
			onLine( info )
		end
	end
end

-- Where the pieces of a chat line that aren't text may be: { location, index = the line's id, link = the piece's linkIndex }.
-- A piece that doesn't tell its linkIndex is tried by its place among all the pieces and among the links
local function ChatPlaces( info )
	local places, tried, links = {}, {}, 0
	for i, span in ipairs( type( info.spans ) == "table" and info.spans or {} ) do
		if type( span ) == "table" and span.kind ~= "TEXT" then
			links = links + 1
			local link = Integer( span.linkIndex )
			for _, index in ipairs( link and { link } or { i, links, links - 1 } ) do
				if not tried[index] then
					tried[index] = true
					places[#places + 1] = { location = "CHAT", index = Integer( info.lineID ), link = index }
				end
			end
		end
	end
	return places
end

-- An item linked in the chat: its tooltip tells neither the copy nor the line. The newest link to an item of this name, and
-- whether others are of a different copy of it
local function FindChatPlace( name )
	local found, text, several = nil, nil, false
	EachChatLine( function( info )
		for _, place in ipairs( ChatPlaces( info ) ) do
			local lines, whole = AskCopy( "GetItemTooltip", place )
			local title = lines and TooltipTexts( place )[1]
			if title and NameKey( title ):sub( 1, #name ) == NameKey( name ) then
				several = several or text ~= nil and text ~= whole
				if not found or place.index > found.index then
					found, text = place, whole
				end
			end
		end
	end )
	return found, several
end

-- What the inventory would tell of a copy, from the head of its tooltip: its name, kind, and aging or mix
local function CopyFromTexts( texts, name )
	local copy = { ageLevel = 0 }
	for i, text in ipairs( texts ) do
		if text:find( "^%-%-%-" ) then
			break
		end
		if i == 1 then
			text = text:sub( #name + 1 )
		end
		local aging = Integer( text:match( "%+%s*(%d+)" ) )
		if aging and aging <= MAX_AGE then
			copy.ageLevel = aging
		elseif i > 1 and text:lower():find( "%f[%a]mix%f[%A]" ) then
			copy.craft = "MIXED"
		end
	end
	return copy
end

-- Every table in what a shop answers that is a copy of the item
local function CollectCopies( data, id, copies, depth )
	if (data.itemID or data.id) == id then
		copies[#copies + 1] = data
		return
	end
	for _, member in pairs( data ) do
		if type( member ) == "table" and depth > 0 then
			CollectCopies( member, id, copies, depth - 1 )
		end
	end
end

local function ShopCopies( id )
	local copies = {}
	for _, name in ipairs( { "GetPlayerShop", "GetMyShop" } ) do
		local ok, shop = pcall( function() return C_PersonalShop[name]() end )
		if ok and type( shop ) == "table" and #copies == 0 then
			CollectCopies( shop, id, copies, 4 )
		end
	end
	return copies
end

-- What sets a copy apart for the Market, as one text. The shop's list leaves the sockets out: GetItemStats has them
local function CopyKey( copy, location )
	local sockets = SocketsFromTooltip( AskCopy( "GetItemStats", { location = location }, copy ) or copy )
	local parts = { Field( copy, { "agelevel" } ) or 0, Field( copy, { "craft" } ) or "", Field( copy, { "mixname" } ) or "" }
	for _, field in ipairs( { "type", "gem", "extendedType", "extendedGem" } ) do
		parts[#parts + 1] = sockets[field] or 0
	end
	for i, part in ipairs( parts ) do
		parts[i] = tostring( part )
	end
	return table.concat( parts, ":" )
end

-- An item in a player's shop: its tooltip doesn't tell which copy it is, and GetItemTooltip doesn't answer for shops.
-- nil too when the shop has copies that differ, as any of them would be a guess
local function FindShopCopy( id, location )
	local copies = ShopCopies( id )
	for _, copy in ipairs( copies ) do
		if CopyKey( copy, location ) ~= CopyKey( copies[1], location ) then
			print( "Price Check: this shop has different copies of this item, and the game doesn't say which one this is" )
			return nil
		end
	end
	return copies[1]
end

-- Every text in a table, and the numbers under a name with "mix" in it: mixID = 5, or mix = { id = 5 }
local function CollectMixHints( data, texts, ids, depth, inMix )
	for key, value in pairs( data ) do
		local isMix = inMix or type( key ) == "string" and key:lower():find( "mix", 1, true ) ~= nil
		if type( value ) == "table" then
			if depth > 1 then
				CollectMixHints( value, texts, ids, depth - 1, isMix )
			end
		elseif type( value ) == "string" and value ~= "" then
			texts[#texts + 1] = value
		elseif isMix and (Integer( value ) or 0) > 0 then
			ids[#ids + 1] = Integer( value )
		end
	end
end

-- The fields' names are guesses from the web API and World of Warcraft's: /pc debug copies the ones the game really gives
local function ItemFromTooltip( data )
	local id, code = Integer( data.itemID or data.id ), data.code
	local name, wearable = type( data.name ) == "string" and data.name or nil, nil
	if id and C_Item and C_Item.GetItemInfo then
		local ok, info = pcall( C_Item.GetItemInfo, id )
		if ok then
			if type( info ) == "table" then
				wearable = type( info.slots ) == "table" and next( info.slots ) ~= nil
				info = info.name or info.itemName
			end
			name = name or type( info ) == "string" and info or nil
		end
	end

	local copy, place, unread = nil, data, nil
	if data.location == "CHAT" then
		local line, several = FindChatPlace( name or "" )
		if name and line then
			place = line
			copy = CopyFromTexts( TooltipTexts( line ), name )
			if several then
				print( "Price Check: the chat has different copies of this item, so this is the newest. Compare the aging and the mix" )
			end
		end
	elseif tostring( data.location ):find( "SHOP", 1, true ) then
		copy = FindShopCopy( id, data.location )
		if copy and Field( copy, { "sockets", "itemsockettype", "sockettype" } ) == nil and not AskCopy( "GetItemStats", data, copy ) then
			unread = "sockets"
		end
		if copy and Field( copy, { "itemage", "age", "aging", "agelevel" } ) == nil and Field( copy, { "craft" } ) == nil then
			unread = "details"
		end
	else
		copy = FindCopy( data )
	end
	if copy then
		data = copy
	elseif name and wearable ~= false then
		unread = "details"
		print( "Price Check: this copy's aging, mix and sockets couldn't be read, so the price is a plain one's" )
	end

	local age = Integer( Field( data, { "itemage", "age", "aging", "agelevel" } ) )
	-- A "+2" in the name is part of it, as in "Triadic Earrings +2": the game tells the aging apart, in ageLevel
	if not id and not name then
		return nil
	end
	local stats = AskCopy( "GetItemStats", place, copy ) or {}
	local sockets = SocketsFromTooltip( data )
	if not sockets.type and not sockets.extendedType then
		sockets = SocketsFromTooltip( stats )
	end
	local mix, mixName = Field( data, { "itemmix", "mix", "mixid" } ), Field( data, { "mixname" } )
	if type( mix ) == "table" then
		mix, mixName = mix.id, mixName or mix.name
	elseif type( mix ) == "string" and not tonumber( mix ) then
		mix, mixName = nil, mixName or mix
	end
	mix = Integer( mix )
	mixName = type( mixName ) == "string" and mixName ~= "" and mixName or nil
	local mixLines, mixIDs
	if IsMarkedMixed( data, 2 ) then
		-- craft = "MIXED". Its ageLevel is neither an aging nor the web API's id of the mix
		age = 0
		if mixName and MIXED_FLAGS[mixName:lower()] then
			mixName = nil
		end
		if (mix or 0) == 0 and not mixName then
			mixLines, mixIDs = TooltipTexts( place, copy ), {}
			CollectMixHints( stats, mixLines, mixIDs, 3 )
			CollectMixHints( data, mixLines, mixIDs, 3 )
		end
	end
	if (mix or 0) > 0 or mixName then
		age = 0    -- a mixed item can't be aged
	end
	return {
		-- By name when there is one, as /pc does: the tooltip's id found no sales for an item that /pc finds
		id = not name and id or nil,
		name = name,
		age = age,
		code = code,
		wearable = wearable,
		unread = unread,
		mix = mix,
		mixName = mixName,
		mixLines = mixLines,
		mixIDs = mixIDs,
		sockets = sockets,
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
	return Describe( answer, 5 ):sub( 1, 8000 )
end

-- The inventory's entries with the tooltip's id, or the first one when there is none: the whole of it would be cut
local function DescribeCopies( data )
	if not (C_Inventory and C_Inventory.GetItems) then
		return "missing"
	end
	local ok, items = pcall( C_Inventory.GetItems, data.bag or data.location )
	if not ok or type( items ) ~= "table" then
		return tostring( items )
	end
	local copies = {}
	for _, entry in pairs( items ) do
		if type( entry ) == "table" and (entry.id or entry.itemID) == data.id then
			copies[#copies + 1] = entry
		end
	end
	if #copies > 0 then
		return Describe( copies, 6 )
	end
	local _, first = next( items )
	return "no such id, first entry: " .. Describe( first, 6 )
end

local function ItemName( id )
	local ok, info = pcall( function() return C_Item.GetItemInfo( id ) end )
	return ok and type( info ) == "table" and info.name or nil
end

-- The chat lines with a link that isn't this AddOn's own text, when they name the item
local function DescribeChat( name )
	local result = { tab = Answer( C_ChatInfo, "GetShownTab" ), linked = 0, lines = {} }
	EachChatLine( function( info )
		local places = ChatPlaces( info )
		if #places == 0 then
			return
		end
		result.linked = result.linked + 1
		local text = Describe( info, 5 )
		if #result.lines < 3 and text:lower():find( name:lower(), 1, true ) then
			local tooltips = {}
			for i, place in ipairs( places ) do
				tooltips[i] = place.link .. ": " .. Answer( C_Item, "GetItemTooltip", "CHAT", place.index, place.link ):sub( -700 )
					.. " STATS " .. Answer( C_Item, "GetItemStats", "CHAT", place.index, place.link ):sub( 1, 700 )
			end
			result.lines[#result.lines + 1] = { info = text:sub( 1, 1500 ), tooltips = tooltips }
		end
	end )
	return Describe( result, 5 )
end

-- Runs onPart with the place of each part of the game's interface that is drawn: its name, x, y, width, height
local function EachPart( onPart )
	if not (C_GameUI and C_GameUI.GetPartRect) then
		return
	end
	-- GetParts may list names, or tables with one. These are the ones Boss Timers knows
	local names = { MENU_BAR = true, POTION_BELT = true, ACTION_BAR = true }
	local ok, parts = pcall( function() return C_GameUI.GetParts() end )
	for key, part in pairs( ok and type( parts ) == "table" and parts or {} ) do
		local name = type( part ) == "table" and (part.name or part.id or part.part) or type( part ) == "string" and part or key
		if type( name ) == "string" then
			names[name] = true
		end
	end
	for name in pairs( names ) do
		local found, x, y, width, height = pcall( C_GameUI.GetPartRect, name )
		if found and tonumber( x ) and tonumber( y ) and tonumber( width ) and tonumber( height ) then
			onPart( name, x, y, width, height )
		end
	end
end

-- What the game tells of where things are on the screen
local function DescribePlaces()
	local tooltip = hovered and hovered.tooltip
	local methods = {}
	pcall( function()
		local meta = getmetatable( tooltip )
		for _, object in pairs( { tooltip, meta and meta.__index } ) do
			for name in pairs( type( object ) == "table" and object or {} ) do
				methods[#methods + 1] = tostring( name )
			end
		end
	end )
	table.sort( methods )

	local rects = {}
	EachPart( function( name, x, y, width, height )
		rects[name] = ("%d %d %d %d"):format( x, y, width, height )
	end )
	return Describe( {
		cursor = Describe( { GetCursorPosition() }, 1 ),
		screen = Describe( { C_UI.GetScreenSize() }, 1 ),
		rects = rects,
		layer = Answer( window, "GetFrameStrata", window ) .. Answer( window, "GetFrameLevel", window ),
		tooltip = table.concat( methods, " " ),
	}, 3 )
end

-- The item's copies in the shop, or its first entries when none has the id
local function DescribeShop( id, location )
	local copies = ShopCopies( id )
	if #copies > 0 then
		local stats = {}
		for i, copy in ipairs( copies ) do
			stats[i] = Answer( C_Item, "GetItemStats", location, copy.index )
		end
		return Describe( { copies = copies, stats = stats }, 6 ):sub( 1, 6000 )
	end
	return "no such id: " .. Answer( C_PersonalShop, "GetPlayerShop" ):sub( 1, 3000 )
end

local function RecordDebug()
	local data = hovered and hovered.data
	local id = data and (data.itemID or data.id)
	db.debug = {
		problem = hotkeyProblem,
		places = DescribePlaces(),
		shop = data and tostring( data.location ):find( "SHOP", 1, true ) and DescribeShop( id, data.location ) or nil,
		chat = data and data.location == "CHAT" and DescribeChat( ItemName( id ) or "?" ) or nil,
		item = data and Describe( data, 5 ) or "no item tooltip seen",
		info = Answer( C_Item, "GetItemInfo", id ),
		tooltip = data and Answer( C_Item, "GetItemTooltip", data.location, data.index or data.slot ),
		equipped = data and Answer( C_Inventory, "GetEquippedItem", data.slot ),
		inventory = data and DescribeCopies( data ),
		stats = data and Answer( C_Item, "GetItemStats", data.location, data.index or data.slot ),
	}
end

-- Beside the item's tooltip: at its right, or at its left where the screen ends. The game doesn't tell where the tooltip
-- is, but it stands on the item's top edge, centered. A place chosen by dragging stays saved
local function MoveToItem( data )
	local x, y = GetCursorPosition()
	local screenWidth, screenHeight = C_UI.GetScreenSize()
	if not (x and y and screenWidth and screenHeight) then
		return
	end
	local left = x + CURSOR_GAP
	if left + WINDOW_WIDTH > screenWidth then
		left = x - CURSOR_GAP - WINDOW_WIDTH
	end
	left = math.max( 0, math.min( left, screenWidth - WINDOW_WIDTH ) )

	-- The mouse may be anywhere on the item: its whole height up is never under its top edge
	local bottom = y - CHAT_LINE
	if data.location ~= "CHAT" then
		local ok, info = pcall( function() return C_Item.GetItemInfo( data.itemID or data.id ) end )
		bottom = y - (ok and type( info ) == "table" and tonumber( info.height ) or 0)
	end
	bottom = math.min( bottom, screenHeight )

	-- Nor over the parts at the bottom of the screen, which are drawn over the window. The chat is only text behind it
	local lowest = bottom
	EachPart( function( name, partX, partY, width )
		if name ~= "CHAT_LOG" and partY > lowest - MAX_LIFT and partY > screenHeight / 2 and partX < left + WINDOW_WIDTH and partX + width > left then
			bottom = math.min( bottom, partY - HUD_GAP )
		end
	end )
	window:SetPosition( math.floor( left ), math.floor( math.max( 0, bottom - windowHeight ) ) )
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
		local data = hovered.data
		ns.Lookup( item )    -- first, as it sets the window's height
		if window then
			MoveToItem( data )
		end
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
	local category = current and MixCategory( current.code )
	db.debug.mixes = category and mixes[category] and Describe( mixes[category], 2 ):sub( 1, 6000 ) or "not loaded"
	local copied = C_Clipboard and C_Clipboard.SetText and pcall( C_Clipboard.SetText, Describe( db.debug, 1 ) )
	print( "Price Check: item: " .. db.debug.item:sub( 1, 300 ) )
	print( "Price Check: " .. (copied and "the details were sent to the clipboard. " or "") .. "/reload saves them too" )
end

---------------------------------------------------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------------------------------------------------

local function CreateWindow()
	local loaded = C_UI.LoadWindow( "price-check.uiml", "price-check.uiss" )
	for _, id in ipairs( { "item", "median", "stats", "status", "age_value", "mix_value", "row_age", "row_mix", "row_socket", "row_socket_gem", "row_extended", "row_extended_gem", "body" } ) do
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
	for id, step in pairs( { age_down5 = -5, age_down = -1, age_up = 1, age_up5 = 5 } ) do
		loaded:GetElement( id ):SetScript( "OnClick", function() StepAge( step ) end )
	end
	mixList, mixTemplate = loaded:GetElement( "mix_list" ), loaded:GetElement( "mix_template" )
	loaded:GetElement( "mix_open" ):SetScript( "OnClick", ToggleMixes )
	for id, fields in pairs( SOCKET_FIELDS ) do
		for kind = 0, #SOCKET_NAMES do
			local color = loaded:GetElement( id .. "_type" .. kind )
			elements[id .. "_type" .. kind] = color
			color:SetScript( "OnClick", function() SetSocket( fields, kind ) end )
			color:SetTooltip( SOCKET_NAMES[kind] or "No socket", "small" )
		end
		for i = 1, PRISMATIC - 1 do
			local color = loaded:GetElement( id .. "_gem" .. i )
			elements[id .. "_gem" .. i] = color
			color:SetScript( "OnClick", function() SetGemColor( fields, i ) end )
			color:SetTooltip( SOCKET_NAMES[i], "small" )
		end
		for level = 0, #GEM_BONUS do
			elements[id .. level] = loaded:GetElement( id .. level )
			elements[id .. level]:SetScript( "OnClick", function() SetGem( fields, level ) end )
		end
	end
	loaded:GetElement( "close" ):SetScript( "OnClick", function()
		window:Hide()
	end )

	for _, strata in ipairs( loaded.SetFrameStrata and STRATA or {} ) do
		if pcall( function() loaded:SetFrameStrata( strata ) end ) then
			break
		end
	end
	if loaded.SetCloseOnEscape then
		loaded:SetCloseOnEscape( true )
	end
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
		print( "Price Check: /pc <item name> | show | hide | debug. Or Ctrl + D over an item" )
	elseif command == "show" then
		window:Show()
	elseif command == "hide" then
		window:Hide()
	elseif command == "debug" then
		CopyDebug()
	else
		-- Only the item: its aging, mix and sockets are chosen in the window
		local base = text:match( "^(.-)%s*%+%d+$" )
		ns.Lookup( { name = text, base = base ~= "" and base or nil } )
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
