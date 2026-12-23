--[[
	SRX Admin System | AssetUtilities
	Standalone helpers for the in-game assets (no _G dependencies, safe to require from anywhere).

	Fingerprint(instance)
		A deterministic fingerprint of a template tree: class + name + attributes + a fixed set of visual properties
		of every instance (children sorted, so their order doesn't matter). Numbers are rounded to thousandths and
		printed as integers, so Roblox and Lune (which builds the model) produce exactly the same fingerprint.

	FindCustomizable(roots)
		The SRX_CustomizableAssets folder of the running SRX (SRX_Loader leaves it where it was).

	PlaceTemplates(systemScript, customizable)
		Moves every template in SRX_Assets/SRX_Templates to where it's used: SRX_Client/Assets for the ones players show,
		SRX_Assets for the rest. When the game edited its copy in SRX_CustomizableAssets, that one is used instead. Copies
		that still exactly match one SRX shipped (StockFingerprints) aren't, or they'd keep hiding newer designs: SRX_Loader
		and SRX_CustomizableAssets belong to the game, so package updates never replace them.
		SRX_Loader swaps the direct children of those two folders for the game's copies before any of this runs, edited or
		not, which is why the templates start out in a folder of their own.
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
-- the templates as SRX shipped them, in its defaults and in SRX_CustomizableAssets (generated with Lune from the released
-- models; the model build checks that these still match). Whenever a template changes, the version it had goes here too
----------------------------------------------------------------
AssetUtilities.StockFingerprints = {
	SRX_RANKTAG = {
		["dc7c3d2d74495c1b:2226"] = "2.0.1",
		["4b96818afc387ccc:2929"] = "3.0.0",
	},
	SRX_FROZENTAG = {
		["5bb2fb7fb3581f73:937"] = "2.0.1",
		["ca92bd3b77e2a095:2196"] = "3.0.0",
	},
	SRX_HelpTicket = {
		["3324e63ff8c4fc79:12204"] = "2.0.1",
		["353067832f24c347:23016"] = "3.0.0",
	},
	AnnouncementTemplate = {
		["f7456e97a61b5ecf:5279"] = "2.0.1",
		["154a4a0ad49ead20:5567"] = "3.0.0",
		["c376cb92acd7a1bc:5567"] = "3.1.0",
	},
	WarningTemplate = {
		["5d95ffc3be0e6acb:5733"] = "2.0.1",
		["db5872603335bd0a:6477"] = "3.0.0",
		["f2d55cdcd171d5a6:6477"] = "3.1.0",
	},
	NotificationTemplate = {
		["c563750f7a2c9405:2976"] = "2.0.1",
		["ee1a6e9f3a1f86d7:2994"] = "3.0.0",
		["9548ce3ba0e66d33:2994"] = "3.1.0",
	},
} :: { [string]: { [string]: string } }

----------------------------------------------------------------
-- putting the templates in place
----------------------------------------------------------------
local CLIENT_TEMPLATES = { AnnouncementTemplate = true, WarningTemplate = true, NotificationTemplate = true }

function AssetUtilities.FindCustomizable(roots: { Instance }): Instance?
	for _, root in roots do
		-- checked first: a recursive find is far quicker than listing everything in the workspace
		if root:FindFirstChild("SRX_CustomizableAssets", true) then
			for _, instance in root:GetDescendants() do
				if instance.Name == "SRX_CustomizableAssets" and instance.Parent then
					-- SRX_Loader moved the running system out of the SystemDefault folder next to it; in copies of SRX that
					-- aren't running, like backups, it's still in there
					local systemDefault = instance.Parent:FindFirstChild("SystemDefault")
					if systemDefault and systemDefault:FindFirstChild("SRX_Admin_System") == nil then
						return instance
					end
				end
			end
		end
	end
	return nil
end

-- the game's copy of a template, unless it's exactly one SRX shipped
local function findEditedCopy(customizable: Instance?, side: string, name: string): Instance?
	local folder = if customizable then customizable:FindFirstChild(side) else nil
	local copy = if folder then folder:FindFirstChild(name) else nil
	if copy == nil then
		return nil
	end
	local stock = AssetUtilities.StockFingerprints[name]
	if stock and stock[AssetUtilities.Fingerprint(copy)] ~= nil then
		return nil
	end
	return copy
end

-- returns the names of the templates that are the game's own
function AssetUtilities.PlaceTemplates(systemScript: Instance, customizable: Instance?): { string }
	local edited = {}
	local assets = systemScript:FindFirstChild("SRX_Assets")
	local client = systemScript:FindFirstChild("SRX_Client")
	local clientAssets = if client then client:FindFirstChild("Assets") else nil
	local templates = if assets then assets:FindFirstChild("SRX_Templates") else nil
	if templates == nil then
		return edited
	end

	for _, template in templates:GetChildren() do
		local name = template.Name
		local isClient = CLIENT_TEMPLATES[name] == true
		local ok, copy = pcall(findEditedCopy, customizable, if isClient then "Client" else "Server", name)
		if not ok then
			warn("SRX | couldn't check the game's " .. name .. ", so SRX's own is used: " .. tostring(copy))
			copy = nil
		end
		if copy then
			table.insert(edited, name)
		end
		(copy or template).Parent = if isClient then clientAssets else assets
	end
	templates:Destroy()
	return edited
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
