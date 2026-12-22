--[[
	SRX Admin System | AssetUtilities
	Standalone helpers for the in-game assets (no _G dependencies, safe to require from anywhere).

	Fingerprint(instance)
		A deterministic fingerprint of a template tree: class + name + attributes + a fixed set of visual properties
		of every instance (children sorted, so their order doesn't matter). Numbers are rounded to thousandths and
		printed as integers, so Roblox and Lune (which builds the model) produce exactly the same fingerprint.

	UpgradeStockAssets(systemScript)
		SRX_Loader replaces the package defaults with the copies in SRX_CustomizableAssets. In games set up with
		2.0.1 those copies are usually untouched stock assets, which would keep hiding the modern (v3) defaults. This
		swaps every asset in SRX_Assets / SRX_Client.Assets whose fingerprint exactly matches a stock 2.0.1 asset for
		a copy of the modern default kept in SRX_ModernAssets. Modified copies are left alone. pcall-safe and
		idempotent (an upgraded asset no longer matches a stock fingerprint).

	ApplyRankTag(tag, rankName, rankColour, isStaff)
		Styles an overhead rank tag. Works with the 2.0.1 structure (RankText / Overlay) and the v3 one (adds an
		optional Stroke and StaffBadge).
]]

local AssetUtilities = {}

-- templates built for v3 carry this attribute; scripts use it to pick the modern behaviour
AssetUtilities.VersionAttribute = "SRXTemplateVersion"
AssetUtilities.TemplateVersion = 3

----------------------------------------------------------------
-- fingerprints
----------------------------------------------------------------
-- only long-standing properties that read the same in Roblox and Lune (no deprecated aliases such as
-- GuiObject.Transparency, which Lune can't read)
local GUI_OBJECT = {
	"Active",
	"AnchorPoint",
	"AutomaticSize",
	"BackgroundColor3",
	"BackgroundTransparency",
	"BorderColor3",
	"BorderSizePixel",
	"ClipsDescendants",
	"LayoutOrder",
	"Position",
	"Rotation",
	"Size",
	"SizeConstraint",
	"Visible",
	"ZIndex",
}

local TEXT = {
	"FontFace",
	"LineHeight",
	"RichText",
	"Text",
	"TextColor3",
	"TextScaled",
	"TextSize",
	"TextStrokeColor3",
	"TextStrokeTransparency",
	"TextTransparency",
	"TextTruncate",
	"TextWrapped",
	"TextXAlignment",
	"TextYAlignment",
}

local IMAGE = { "Image", "ImageColor3", "ImageRectOffset", "ImageRectSize", "ImageTransparency", "ScaleType" }

local function join(...: { string }): { string }
	local result = {}
	for _, list in { ... } do
		for _, name in list do
			table.insert(result, name)
		end
	end
	return result
end

local PROPERTIES: { [string]: { string } } = {
	BillboardGui = {
		"Active",
		"AlwaysOnTop",
		"ClipsDescendants",
		"Enabled",
		"ExtentsOffset",
		"ExtentsOffsetWorldSpace",
		"LightInfluence",
		"MaxDistance",
		"ResetOnSpawn",
		"Size",
		"SizeOffset",
		"StudsOffset",
		"StudsOffsetWorldSpace",
		"ZIndexBehavior",
	},
	ScreenGui = { "DisplayOrder", "Enabled", "IgnoreGuiInset", "ResetOnSpawn", "ZIndexBehavior" },
	Frame = GUI_OBJECT,
	TextLabel = join(GUI_OBJECT, TEXT),
	TextButton = join(GUI_OBJECT, TEXT, { "AutoButtonColor" }),
	TextBox = join(GUI_OBJECT, TEXT, { "ClearTextOnFocus", "MultiLine", "PlaceholderColor3", "PlaceholderText", "TextEditable" }),
	ImageLabel = join(GUI_OBJECT, IMAGE),
	ImageButton = join(GUI_OBJECT, IMAGE, { "AutoButtonColor" }),
	ScrollingFrame = join(
		GUI_OBJECT,
		{ "AutomaticCanvasSize", "CanvasSize", "ScrollBarImageColor3", "ScrollBarThickness", "ScrollingDirection" }
	),
	UICorner = { "CornerRadius" },
	UIStroke = { "ApplyStrokeMode", "Color", "LineJoinMode", "Thickness", "Transparency" },
	UIListLayout = { "FillDirection", "HorizontalAlignment", "Padding", "SortOrder", "VerticalAlignment" },
	UIGridLayout = {
		"CellPadding",
		"CellSize",
		"FillDirection",
		"HorizontalAlignment",
		"SortOrder",
		"StartCorner",
		"VerticalAlignment",
	},
	UIPadding = { "PaddingBottom", "PaddingLeft", "PaddingRight", "PaddingTop" },
	UIAspectRatioConstraint = { "AspectRatio", "AspectType", "DominantAxis" },
	UISizeConstraint = { "MaxSize", "MinSize" },
	UITextSizeConstraint = { "MaxTextSize", "MinTextSize" },
	UIScale = { "Scale" },
	UIGradient = { "Color", "Enabled", "Offset", "Rotation", "Transparency" },
}

-- thousandths printed as an integer: identical in every environment (no float printing involved)
local function formatNumber(value: number): string
	if value ~= value then
		return "nan"
	elseif value == math.huge then
		return "inf"
	elseif value == -math.huge then
		return "-inf"
	end
	local scaled = math.round(value * 1000)
	if scaled == 0 then
		return "0"
	elseif math.abs(scaled) >= 2 ^ 53 then
		return if scaled > 0 then "big" else "-big"
	end
	return string.format("%d", scaled)
end

local function formatValue(value: any): string
	local kind = typeof(value)
	if kind == "number" then
		return formatNumber(value)
	elseif kind == "boolean" then
		return if value then "T" else "F"
	elseif kind == "string" then
		return #value .. ":" .. value
	elseif kind == "EnumItem" then
		return value.Name
	elseif kind == "Color3" then
		return string.format("#%d,%d,%d", math.round(value.R * 255), math.round(value.G * 255), math.round(value.B * 255))
	elseif kind == "UDim" then
		return "(" .. formatNumber(value.Scale) .. "," .. formatNumber(value.Offset) .. ")"
	elseif kind == "UDim2" then
		return "("
			.. formatNumber(value.X.Scale)
			.. ","
			.. formatNumber(value.X.Offset)
			.. ","
			.. formatNumber(value.Y.Scale)
			.. ","
			.. formatNumber(value.Y.Offset)
			.. ")"
	elseif kind == "Vector2" then
		return "(" .. formatNumber(value.X) .. "," .. formatNumber(value.Y) .. ")"
	elseif kind == "Vector3" then
		return "(" .. formatNumber(value.X) .. "," .. formatNumber(value.Y) .. "," .. formatNumber(value.Z) .. ")"
	elseif kind == "Font" then
		return formatValue(value.Family) .. "|" .. value.Weight.Name .. "|" .. value.Style.Name
	elseif kind == "ColorSequence" or kind == "NumberSequence" then
		local keypoints = {}
		for _, keypoint in value.Keypoints do
			local envelope = if kind == "NumberSequence" then "/" .. formatNumber(keypoint.Envelope) else ""
			table.insert(keypoints, formatNumber(keypoint.Time) .. "=" .. formatValue(keypoint.Value) .. envelope)
		end
		return "[" .. table.concat(keypoints, " ") .. "]"
	elseif kind == "Rect" then
		return formatValue(value.Min) .. "-" .. formatValue(value.Max)
	elseif kind == "NumberRange" then
		return formatNumber(value.Min) .. ":" .. formatNumber(value.Max)
	end
	return kind
end

local function describe(instance: Instance): string
	local parts = { instance.ClassName, formatValue(instance.Name) }
	local properties = PROPERTIES[instance.ClassName]
	if properties then
		local target: any = instance
		for _, property in properties do
			local ok, value = pcall(function()
				return target[property]
			end)
			table.insert(parts, property .. "=" .. (if ok then formatValue(value) else "?"))
		end
	end

	local attributes = instance:GetAttributes()
	local names = {}
	for name in attributes do
		table.insert(names, name)
	end
	table.sort(names)
	for _, name in names do
		table.insert(parts, "@" .. name .. "=" .. formatValue(attributes[name]))
	end

	local children = {}
	for _, child in instance:GetChildren() do
		table.insert(children, describe(child))
	end
	table.sort(children)
	return table.concat(parts, ";") .. "{" .. table.concat(children, ",") .. "}"
end

-- 32-bit FNV-1a; the multiply by the prime (2^24 + 403) is split so it never leaves exact double range
local function fnv1a(text: string): number
	local hash = 2166136261
	for index = 1, #text do
		hash = bit32.bxor(hash, string.byte(text, index))
		hash = (hash * 403 + bit32.lshift(hash, 24)) % 4294967296
	end
	return hash
end

local function djb2(text: string): number
	local hash = 5381
	for index = 1, #text do
		hash = (hash * 33 + string.byte(text, index)) % 4294967296
	end
	return hash
end

function AssetUtilities.Describe(instance: Instance): string
	return describe(instance)
end

function AssetUtilities.Fingerprint(instance: Instance): string
	local text = describe(instance)
	return string.format("%08x%08x:%d", fnv1a(text), djb2(text), #text)
end

function AssetUtilities.IsModern(instance: Instance): boolean
	return (tonumber(instance:GetAttribute(AssetUtilities.VersionAttribute)) or 0) >= AssetUtilities.TemplateVersion
end

----------------------------------------------------------------
-- stock 2.0.1 assets (generated with Lune from "SRX Admin System 2.0.1 (original).rbxm"; the model build
-- checks that these still match)
----------------------------------------------------------------
AssetUtilities.StockFingerprints = {
	SRX_RANKTAG = {
		["dc7c3d2d74495c1b:2226"] = "2.0.1 default / 2.0.1 customizable copy",
	},
	SRX_FROZENTAG = {
		["5bb2fb7fb3581f73:937"] = "2.0.1 default",
	},
	SRX_HelpTicket = {
		["3324e63ff8c4fc79:12204"] = "2.0.1 default",
	},
	AnnouncementTemplate = {
		["f7456e97a61b5ecf:5279"] = "2.0.1 default / 2.0.1 customizable copy",
	},
	WarningTemplate = {
		["5d95ffc3be0e6acb:5733"] = "2.0.1 default / 2.0.1 customizable copy",
	},
	NotificationTemplate = {
		["c563750f7a2c9405:2976"] = "2.0.1 default / 2.0.1 customizable copy",
	},
} :: { [string]: { [string]: string } }

----------------------------------------------------------------
-- upgrading untouched stock copies
----------------------------------------------------------------
function AssetUtilities.UpgradeStockAssets(systemScript: Instance): { string }
	local upgraded = {}
	local ok, problem = pcall(function()
		local modern = systemScript:FindFirstChild("SRX_ModernAssets")
		if modern == nil then
			return
		end
		local client = systemScript:FindFirstChild("SRX_Client")
		local folders = {
			{ systemScript:FindFirstChild("SRX_Assets"), modern:FindFirstChild("Server") },
			{ if client then client:FindFirstChild("Assets") else nil, modern:FindFirstChild("Client") },
		}
		for _, pair in folders do
			local folder, defaults = pair[1], pair[2]
			if folder and defaults then
				for _, asset in folder:GetChildren() do
					local replacement = defaults:FindFirstChild(asset.Name)
					local stock = AssetUtilities.StockFingerprints[asset.Name]
					if
						replacement
						and stock
						and replacement.ClassName == asset.ClassName
						and stock[AssetUtilities.Fingerprint(asset)] ~= nil
					then
						local name = asset.Name
						local fresh = replacement:Clone()
						asset:Destroy()
						fresh.Parent = folder
						table.insert(upgraded, folder.Name .. "/" .. name)
					end
				end
			end
		end
	end)
	if not ok then
		warn("SRX | couldn't upgrade the stock assets: " .. tostring(problem))
		return upgraded, tostring(problem)
	end
	return upgraded
end

----------------------------------------------------------------
-- rank tags
----------------------------------------------------------------
local WHITE = Color3.new(1, 1, 1)
local DARK = Color3.fromRGB(7, 9, 15)

local function luminance(colour: Color3): number
	return 0.2126 * colour.R + 0.7152 * colour.G + 0.0722 * colour.B
end

function AssetUtilities.ApplyRankTag(tag: Instance, rankName: string, rankColour: Color3, isStaff: boolean?)
	-- 2.0.1 contract, kept for customised tags: every RankText gets the rank, every Overlay frame the rank colour
	for _, descendant in tag:GetDescendants() do
		local name = string.lower(descendant.Name)
		if name == "ranktext" and descendant:IsA("TextLabel") then
			descendant.Text = rankName
			descendant.TextColor3 = rankColour
		elseif name == "overlay" and descendant:IsA("Frame") then
			descendant.BackgroundColor3 = rankColour
		end
	end

	-- v3 additions, each optional
	local main = tag:FindFirstChild("Main")
	if main == nil then
		return
	end
	local stroke = main:FindFirstChild("Stroke")
	if stroke and stroke:IsA("UIStroke") then
		stroke.Color = rankColour
	end
	local badge = main:FindFirstChild("StaffBadge")
	if badge and badge:IsA("GuiObject") then
		badge.Visible = isStaff == true
		badge.BackgroundColor3 = rankColour
		local label = badge:FindFirstChild("Label")
		if label and label:IsA("TextLabel") then
			label.TextColor3 = if luminance(rankColour) > 0.6 then DARK else WHITE
		end
	end
	if AssetUtilities.IsModern(tag) then
		-- the v3 pill is dark, so dark rank colours are lifted to stay readable
		local text = main:FindFirstChild("Text")
		local rankText = if text then text:FindFirstChild("RankText") else nil
		if rankText and rankText:IsA("TextLabel") and luminance(rankColour) < 0.5 then
			rankText.TextColor3 = rankColour:Lerp(WHITE, 0.45)
		end
	end
end

return AssetUtilities
