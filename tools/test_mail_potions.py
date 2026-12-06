"""Mailbox potion protection and loading-data tests using the real Lua handler."""

import unittest

import test_fill_bags


class MailPotionTests(unittest.TestCase):
    def setUp(self):
        test_fill_bags.FillBagsTests.setUp(self)
        self.lua.execute("""
            Enum.BagIndex.ReagentBag = 0
            AM.Core.GetBestKnownPrice = function() return nil end
            bank[0] = {}
            SendMailFrame = CreateFrame("Frame", "TestSendMail")
            BankFrame:Hide()
            SendMailNameEditBox = nil
            SendMailSubjectEditBox = nil
            ATTACHMENTS_MAX_SEND = 12
            GetSendMailItem = function() return nil end
            secret = {}
            issecretvalue = function(value) return value == secret end
            classifications = {
                [1] = {0, 1}, [2] = {0, 1}, [3] = {0, 1},
                [4] = {7, 7}, [5] = {0, 2}, [6] = {0, 5},
                [7] = {nil, nil}, [8] = {0, secret}, [9] = {7, 7}, [10] = {0/0, 1},
            }
            AM.settings.ignoredSell = {}
            AM.Core.GetItemInfo = function(id)
                return "Item" .. id, nil, id == 1 and 0 or (id == 2 and 3 or 1), nil, nil, nil, nil, nil, nil, nil, 0
            end
            C_Item.GetItemInfoInstant = function(id)
                local c = classifications[id]
                if id == 9 then error("item data unavailable") end
                if not c then return nil end
                return nil, nil, nil, nil, nil, c[1], c[2]
            end
            lines = {}
            GameTooltip = {
                SetOwner = function() end,
                AddLine = function(_, text) lines[#lines + 1] = text end,
                AddDoubleLine = function() end,
                Show = function() end,
                Hide = function() end,
            }
            AM.Logistics.ApplyBreakers()
        """)

    def test_potions_all_qualities_and_unknowns_held_back(self):
        self.lua.execute("""
            for i = 1, 10 do bank[0][i] = item(i) end
            local list, _, _, unknown = AM.Logistics.GetMailLootItems()
            assert(#list == 2 and list[1].id == 4 and list[2].id == 5)
            assert(unknown == 4)
            local load = frames.AMSendMailBar._loadBtn
            AM.Logistics.ApplyBreakers()
            assert(load._label.text == "Load AH Loot (2)*")
            load.scripts.OnEnter(load)
            local text = table.concat(lines, "|")
            assert(text:find("Potions are always kept", 1, true))
            assert(text:find("4 stack(s) skipped", 1, true))
            load.scripts.OnClick()
            assert(#requests == 2 and requests[1][2] == 4 and requests[2][2] == 5)
            assert(output[#output]:find("classification unavailable", 1, true))
        """)

    def test_revalidates_before_each_attachment(self):
        self.lua.execute("""
            bank[0][1], bank[0][2], bank[0][3] = item(4), item(5), item(4)
            transfer = function(_, slot)
                if slot == 1 then
                    bank[0][2] = item(1)
                    classifications[4] = {nil, nil}
                end
            end
            frames.AMSendMailBar._loadBtn.scripts.OnClick()
            assert(#requests == 1 and requests[1][2] == 1)
            assert(output[#output]:find("2 changed or unclassified", 1, true))
        """)

    def test_missing_classification_api_blocks_mail_loading(self):
        self.lua.execute("""
            bank[0][1] = item(4)
            C_Item.GetItemInfoInstant = nil
            GetItemInfoInstant = nil
            local list, _, _, unknown = AM.Logistics.GetMailLootItems()
            assert(#list == 0 and unknown == 1)
            frames.AMSendMailBar._loadBtn.scripts.OnClick()
            assert(#requests == 0)
            assert(output[#output - 1]:find("classification unavailable", 1, true))
        """)


if __name__ == "__main__":
    unittest.main()
