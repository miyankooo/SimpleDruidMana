local AbbreviateLargeNumbers = AbbreviateLargeNumbers
local GetCVar = C_CVar.GetCVar
local GetCVarBool = C_CVar.GetCVarBool
local UnitClassBase = UnitClassBase
local UnitIsDead = UnitIsDead
local UnitIsGhost = UnitIsGhost
local UnitPower = UnitPower
local UnitPowerMax = UnitPowerMax
local UnitPowerPercent = UnitPowerPercent
local UnitPowerType = UnitPowerType
local hooksecurefunc = hooksecurefunc

local initialClassFilename = UnitClassBase("player")
if initialClassFilename and initialClassFilename ~= "DRUID" then
	return
end

local POWER_TYPE_MANA = Enum.PowerType.Mana
local POWER_TYPE_ENERGY = Enum.PowerType.Energy

-- Native AlternatePowerBarBaseTemplate geometry (Blizzard_UnitFrame/Mainline/AlternatePowerBarBase.xml:23,28,35,50,52).
local BAR_WIDTH = 124
local BAR_HEIGHT = 9
local BAR_OFFSET_Y = -2
local BAR_MASK_OFFSET_X = -2
local BAR_MASK_OFFSET_Y = 3
local BAR_TEXT_INSET_X = 2

local MANA_BAR_ATLAS = "UI-HUD-UnitFrame-Player-PortraitOn-Bar-Mana"
local MANA_BAR_MASK_ATLAS = "UI-HUD-UnitFrame-Player-PortraitOn-Bar-Mana-Mask"
local FLAT_BAR_MASK_ATLAS = "Unit_BarMask"
local ENERGY_CLASS_RESOURCE_ATLAS = "UI-HUD-UnitFrame-Player-PortraitOn-ClassResource-Bar-Energy"
local COMBAT_FLASH_STANDARD_ATLAS = "UI-HUD-UnitFrame-Player-PortraitOn-InCombat"
local COMBAT_FLASH_ALTERNATE_ATLAS = "UI-HUD-UnitFrame-Player-PortraitOn-ClassResource-InCombat"

local function ShouldDisplayManaBar(powerType, frameState, healthOnly, nativeAltBarShown)
	if powerType == nil or powerType == POWER_TYPE_MANA then
		return false
	end
	if frameState == "vehicle" or healthOnly or nativeAltBarShown then
		return false
	end
	return true
end

assert(
	ShouldDisplayManaBar(POWER_TYPE_ENERGY, "player", false, false)
		and ShouldDisplayManaBar(Enum.PowerType.Rage, "player", false, false)
		and not ShouldDisplayManaBar(POWER_TYPE_MANA, "player", false, false)
		and not ShouldDisplayManaBar(nil, "player", false, false)
		and not ShouldDisplayManaBar(POWER_TYPE_ENERGY, "vehicle", false, false)
		and not ShouldDisplayManaBar(POWER_TYPE_ENERGY, "player", true, false)
		and not ShouldDisplayManaBar(POWER_TYPE_ENERGY, "player", false, true),
	"SimpleDruidMana: visibility check failed"
)

local eventFrame = CreateFrame("Frame")
local manaBar
local centerText
local leftText
local rightText
local isHovered = false
local isTrackingMana = false

local function UpdateManaText(mana, maxMana)
	centerText:SetText("")
	leftText:SetText("")
	rightText:SetText("")

	if not (isHovered or GetCVarBool("statusText")) then
		return
	end

	local displayMode = GetCVar("statusTextDisplay")
	if displayMode == "PERCENT" then
		centerText:SetFormattedText("%.0f%%", UnitPowerPercent("player", POWER_TYPE_MANA, false, CurveConstants.ScaleTo100))
	elseif displayMode == "BOTH" then
		leftText:SetFormattedText("%.0f%%", UnitPowerPercent("player", POWER_TYPE_MANA, false, CurveConstants.ScaleTo100))
		rightText:SetText(AbbreviateLargeNumbers(mana))
	else
		centerText:SetFormattedText("%s / %s", AbbreviateLargeNumbers(mana), AbbreviateLargeNumbers(maxMana))
	end
end

-- Power values can be secret in combat, so pass them straight to bar and text setters without inspection.
local function UpdateManaValues()
	local mana = UnitPower("player", POWER_TYPE_MANA)
	local maxMana = UnitPowerMax("player", POWER_TYPE_MANA)
	manaBar:SetMinMaxValues(0, maxMana)
	manaBar:SetValue(mana)
	UpdateManaText(mana, maxMana)
end

local function UpdateAliveState()
	local isDeadOrGhost = UnitIsDead("player") or UnitIsGhost("player")
	local statusBarTexture = manaBar:GetStatusBarTexture()
	statusBarTexture:SetDesaturated(isDeadOrGhost)
	statusBarTexture:SetAlpha(isDeadOrGhost and 0.5 or 1)
end

-- Swaps the Energy bar texture directly so combat never hits SetStatusBarTexture on protected ManaBar.
local function SyncPrimaryPowerBarTexture(powerBar)
	if not (manaBar and manaBar:IsShown()) then
		return
	end
	if powerBar ~= PlayerFrame.manabar or PlayerFrame.state ~= "player" then
		return
	end
	if UnitPowerType("player") == POWER_TYPE_ENERGY then
		powerBar:GetStatusBarTexture():SetAtlas(ENERGY_CLASS_RESOURCE_ATLAS)
	end
end

-- Mirrors Blizzard_UnitFrame/Camelot/PlayerFrame.lua using Texture regions only so combat shifts stay safe.
local function SyncPlayerFrameVisuals()
	if PlayerFrame.state == "vehicle" or UNIT_FRAME_SHOW_HEALTH_ONLY then
		return
	end

	local frameContainer = PlayerFrame.PlayerFrameContainer
	local hasAlternateBar = manaBar:IsShown() or PlayerFrame_GetAlternatePowerBar() ~= nil
	local frameFlash = frameContainer.FrameFlash
	local manaBarMask = PlayerFrame.manabar and PlayerFrame.manabar.ManaBarMask

	frameContainer.FrameTexture:SetShown(not hasAlternateBar)
	frameContainer.AlternatePowerFrameTexture:SetShown(hasAlternateBar)
	frameFlash:SetAtlas(
		hasAlternateBar and COMBAT_FLASH_ALTERNATE_ATLAS or COMBAT_FLASH_STANDARD_ATLAS,
		TextureKitConstants.UseAtlasSize
	)
	frameFlash:SetPoint("CENTER", frameFlash:GetParent(), "CENTER", 0, 0)

	if manaBarMask then
		manaBarMask:SetAtlas(
			hasAlternateBar and FLAT_BAR_MASK_ATLAS or MANA_BAR_MASK_ATLAS,
			TextureKitConstants.UseAtlasSize
		)
	end

	SyncPrimaryPowerBarTexture(PlayerFrame.manabar)
end

local function SetManaTrackingEnabled(enabled)
	if isTrackingMana == enabled then
		return
	end
	isTrackingMana = enabled
	if enabled then
		eventFrame:RegisterUnitEvent("UNIT_POWER_UPDATE", "player")
		eventFrame:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
		eventFrame:RegisterUnitEvent("UNIT_MAXPOWER", "player")
		eventFrame:RegisterEvent("PLAYER_DEAD")
		eventFrame:RegisterEvent("PLAYER_ALIVE")
		eventFrame:RegisterEvent("PLAYER_UNGHOST")
		eventFrame:RegisterEvent("CVAR_UPDATE")
	else
		eventFrame:UnregisterEvent("UNIT_POWER_UPDATE")
		eventFrame:UnregisterEvent("UNIT_POWER_FREQUENT")
		eventFrame:UnregisterEvent("UNIT_MAXPOWER")
		eventFrame:UnregisterEvent("PLAYER_DEAD")
		eventFrame:UnregisterEvent("PLAYER_ALIVE")
		eventFrame:UnregisterEvent("PLAYER_UNGHOST")
		eventFrame:UnregisterEvent("CVAR_UPDATE")
	end
end

local function UpdateVisibility()
	local nativeAltBarShown = AlternatePowerBar and AlternatePowerBar:IsShown() or false
	local shouldShow = ShouldDisplayManaBar(
		UnitPowerType("player"),
		PlayerFrame.state,
		UNIT_FRAME_SHOW_HEALTH_ONLY,
		nativeAltBarShown
	)

	SetManaTrackingEnabled(shouldShow)

	if shouldShow then
		manaBar:Show()
		UpdateAliveState()
		UpdateManaValues()
	else
		isHovered = false
		manaBar:Hide()
	end

	SyncPlayerFrameVisuals()
end

local function OnBarEnter()
	isHovered = true
	UpdateManaText(UnitPower("player", POWER_TYPE_MANA), UnitPowerMax("player", POWER_TYPE_MANA))
end

local function OnBarLeave()
	isHovered = false
	UpdateManaText(UnitPower("player", POWER_TYPE_MANA), UnitPowerMax("player", POWER_TYPE_MANA))
end

local function CreateManaBar()
	local contentMain = PlayerFrame.PlayerFrameContent.PlayerFrameContentMain

	manaBar = CreateFrame("StatusBar", nil, contentMain)
	manaBar:SetFrameLevel(contentMain:GetFrameLevel())
	manaBar:SetSize(BAR_WIDTH, BAR_HEIGHT)
	-- Anchor to PlayerFrame.manabar so the bar follows Camelot's x=87 offset instead of Mainline's x=85.
	manaBar:SetPoint("TOPLEFT", PlayerFrame.manabar, "BOTTOMLEFT", 0, BAR_OFFSET_Y)
	manaBar:SetStatusBarTexture(MANA_BAR_ATLAS)
	manaBar:SetStatusBarColor(1, 1, 1)
	manaBar:SetMinMaxValues(0, 1)

	local statusBarTexture = manaBar:GetStatusBarTexture()
	statusBarTexture:SetTexelSnappingBias(0)
	statusBarTexture:SetSnapToPixelGrid(false)

	local mask = manaBar:CreateMaskTexture()
	mask:SetAtlas(
		MANA_BAR_MASK_ATLAS,
		TextureKitConstants.UseAtlasSize,
		nil,
		nil,
		"CLAMPTOBLACKADDITIVE",
		"CLAMPTOBLACKADDITIVE"
	)
	mask:SetTexelSnappingBias(0)
	mask:SetSnapToPixelGrid(false)
	mask:SetPoint("TOPLEFT", manaBar, "TOPLEFT", BAR_MASK_OFFSET_X, BAR_MASK_OFFSET_Y)
	statusBarTexture:AddMaskTexture(mask)

	centerText = manaBar:CreateFontString(nil, "OVERLAY", "TextStatusBarText")
	centerText:SetPoint("CENTER", manaBar, "CENTER", 0, 0)

	leftText = manaBar:CreateFontString(nil, "OVERLAY", "TextStatusBarText")
	leftText:SetPoint("LEFT", manaBar, "LEFT", BAR_TEXT_INSET_X, 0)

	rightText = manaBar:CreateFontString(nil, "OVERLAY", "TextStatusBarText")
	rightText:SetPoint("RIGHT", manaBar, "RIGHT", -BAR_TEXT_INSET_X, 0)

	manaBar:SetMouseMotionEnabled(true)
	manaBar:SetMouseClickEnabled(false)
	manaBar:SetScript("OnEnter", OnBarEnter)
	manaBar:SetScript("OnLeave", OnBarLeave)
	manaBar:Hide()

	hooksecurefunc("PlayerFrame_ToPlayerArt", UpdateVisibility)
	hooksecurefunc("PlayerFrame_ToVehicleArt", UpdateVisibility)
	hooksecurefunc("UnitFrameManaBar_UpdateType", SyncPrimaryPowerBarTexture)

	if AlternatePowerBar then
		AlternatePowerBar:HookScript("OnShow", UpdateVisibility)
		AlternatePowerBar:HookScript("OnHide", UpdateVisibility)
	end
end

local function OnEvent(_, event, ...)
	if event == "UNIT_POWER_UPDATE" or event == "UNIT_POWER_FREQUENT" or event == "UNIT_MAXPOWER" then
		local _, powerToken = ...
		if powerToken == "MANA" then
			UpdateManaValues()
		end
	elseif event == "PLAYER_DEAD" or event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
		UpdateAliveState()
	elseif event == "CVAR_UPDATE" then
		local cvarName = ...
		if cvarName == "statusText" or cvarName == "statusTextDisplay" then
			UpdateManaText(UnitPower("player", POWER_TYPE_MANA), UnitPowerMax("player", POWER_TYPE_MANA))
		end
	elseif event == "PLAYER_ENTERING_WORLD" then
		if not manaBar then
			if UnitClassBase("player") ~= "DRUID" then
				eventFrame:UnregisterAllEvents()
				return
			end
			if not (
				PlayerFrame
				and PlayerFrame.PlayerFrameContainer
				and PlayerFrame.PlayerFrameContainer.AlternatePowerFrameTexture
				and PlayerFrame.PlayerFrameContent
				and PlayerFrame.PlayerFrameContent.PlayerFrameContentMain
				and PlayerFrame.manabar
			) then
				eventFrame:UnregisterAllEvents()
				return
			end
			CreateManaBar()
			eventFrame:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
			eventFrame:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
		end
		UpdateVisibility()
	else
		UpdateVisibility()
	end
end

eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:SetScript("OnEvent", OnEvent)
