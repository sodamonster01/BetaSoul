"""Focused Lua 5.1 tests for the bank Fill Bags button."""

from pathlib import Path
import unittest

from lupa import lua51

ROOT = Path(__file__).resolve().parent.parent


class FillBagsTests(unittest.TestCase):
    def setUp(self):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            frames, output, requests, timers = {}, {}, {}, {}
            local function object()
                local o = { scripts = {}, shown = true }
                setmetatable(o, { __index = function(t, key)
                    if key:sub(1, 1) == "_" then return nil end
                    if key == "CreateFontString" then return function() return object() end end
                    if key == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
                    if key == "SetText" then return function(self, value) self.text = value end end
                    if key == "Show" then return function(self) self.shown = true end end
                    if key == "Hide" then return function(self) self.shown = false end end
                    if key == "IsShown" then return function(self) return self.shown end end
                    if key == "GetFrameLevel" then return function() return 1 end end
                    return function() end
                end })
                return o
            end
            CreateFrame = function(_, name)
                local f = object()
                if name then frames[name] = f end
                return f
            end
            BankFrame = object()
            BankFrame.GetActiveBankType = function() return activeBank end
            activeBank, canView, combat, cursor = 0, true, false, false
            InCombatLockdown = function() return combat end
            CursorHasItem = function() return cursor end
            Enum = { BankType = { Character = 0 }, BagIndex = {
                ReagentBag = 5, CharacterBankTab_1 = 6, CharacterBankTab_9 = 14
            } }
            AM = { settings = { ignoredSell = { [2] = true } }, Core = {}, Stats = {} }
            AM.Subscribe = function() end
            AM.Core.GetBankBagIDs = function() return {} end
            AM.Core.GetItemInfo = function(id)
                if id == 8 then return nil end
                return "item", nil, id == 5 and 0 or 1
            end
            AM.Stats.GetItemMarketSummary = function() return nil end
            C_Item = { GetItemInfoInstant = function(id)
                if id == 7 then return nil end
                return nil, nil, nil, nil, nil, id == 3 and 12 or 7, 0
            end }
            bank = { [6] = {}, [14] = {} }
            tabs = { 6, 14 }
            C_Bank = {
                CanViewBank = function() return canView end,
                FetchPurchasedBankTabIDs = function() return tabs end
            }
            C_Container = {
                GetContainerNumSlots = function(bag) return bank[bag] and 12 or 0 end,
                GetContainerItemInfo = function(bag, slot) return bank[bag] and bank[bag][slot] end,
                GetContainerItemID = function(bag, slot)
                    local info = bank[bag] and bank[bag][slot]
                    return info and info.itemID
                end,
                UseContainerItem = function(bag, slot)
                    requests[#requests + 1] = { bag, slot }
                    if transfer then transfer(bag, slot) end
                end
            }
            C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
            print = function(s) output[#output + 1] = s end
            STANDARD_TEXT_FONT = "font"
            function item(id, count, bound, locked)
                return { itemID = id, stackCount = count or 1, hyperlink = "item:" .. id,
                         isBound = bound or false, isLocked = locked or false }
            end
        """)
        self.lua.execute(
            "assert(loadstring(...))('AzerothMeteorology', AM)",
            (ROOT / "Logistics.lua").read_text(encoding="utf-8"),
        )
        self.lua.execute("AM.Logistics.ApplyBreakers()")

    def test_selection_exclusions_and_last_character_tab(self):
        self.lua.execute("""
            bank[6][1] = item(1, 4)
            bank[6][2] = item(2)
            bank[6][3] = item(3)
            bank[6][4] = item(4, 1, true)
            bank[6][5] = item(5)
            bank[6][6] = item(6, 1, false, true)
            bank[6][7] = item(7)
            bank[6][8] = item(8)
            bank[6][9] = item(6948)
            bank[14][1] = item(9)
            frames.AMBankFillBtn.scripts.OnClick()
            assert(#requests == 2 and requests[1][1] == 6 and requests[2][1] == 14)
            assert(output[#output]:find("incomplete item data", 1, true))
        """)

    def test_capacity_and_partial_stacks_are_left_to_client(self):
        self.lua.execute("""
            bank[6][1], bank[6][2], bank[6][3] = item(1, 10), item(9, 8), item(10, 4)
            transfer = function(bag, slot)
                if slot == 1 then bank[bag][slot].stackCount = 3 end
                if slot == 2 then bank[bag][slot] = nil end
            end
            frames.AMBankFillBtn.scripts.OnClick()
            assert(#requests == 3 and bank[6][1].stackCount == 3 and bank[6][3].stackCount == 4)
            assert(output[#output]:find("requested 3", 1, true))
            assert(output[#output]:find("results depend", 1, true))
        """)

    def test_revalidates_changing_slot_and_stops_when_bank_closes(self):
        self.lua.execute("""
            bank[6][1], bank[6][2], bank[6][3] = item(1), item(9), item(10)
            transfer = function(_, slot)
                if slot == 1 then bank[6][2] = item(2) end
                if slot == 3 then canView = false end
            end
            frames.AMBankFillBtn.scripts.OnClick()
            assert(#requests == 2 and requests[2][2] == 3)
            assert(output[#output]:find("1 changed", 1, true))
            canView = true
            bank[6][4] = item(11)
            transfer = function() canView = false end
            requests = {}
            frames.AMBankFillBtn.scripts.OnClick()
            assert(#requests == 1)
            assert(output[#output]:find("state changed", 1, true))
        """)

    def test_guards_errors_and_unexpected_tab(self):
        self.lua.execute("""
            bank[6][1], bank[6][2] = item(1), item(9)
            combat = true
            frames.AMBankFillBtn.scripts.OnClick()
            combat = false
            cursor = true
            frames.AMBankFillBtn.scripts.OnClick()
            cursor = false
            activeBank = 1
            frames.AMBankFillBtn.scripts.OnClick()
            activeBank = 0
            tabs = { 6, -1 }
            frames.AMBankFillBtn.scripts.OnClick()
            assert(#requests == 0 and output[#output]:find("unexpected", 1, true))
            tabs = { 6 }
            transfer = function() error("client refused") end
            frames.AMBankFillBtn.scripts.OnClick()
            assert(#requests == 1 and output[#output]:find("client refused", 1, true))
        """)

    def test_breaker_hides_and_restores_button(self):
        self.lua.execute("""
            assert(frames.AMBankFillBtn.shown)
            AM.settings.showBankButtons = false
            AM.Logistics.ApplyBreakers()
            assert(not frames.AMBankFillBtn.shown)
            AM.settings.showBankButtons = true
            AM.Logistics.ApplyBreakers()
            assert(frames.AMBankFillBtn.shown)
        """)


if __name__ == "__main__":
    unittest.main()
