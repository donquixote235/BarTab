-- BarTab: the user's guide window (/bartab guide), and the one-time tip at
-- login (first install, or after an update).
-- Shares BarTab's private namespace; see the top of BarTab.lua.
local _, ns = ...
setfenv(1, ns)

local function H(text) return "|cffffd100" .. text .. "|r" end   -- a heading
local function C(text) return "|cff80c0ff" .. text .. "|r" end   -- a command or click
local B = "  - "                                                   -- a bullet

-- Each page: a title for the list on the left, and its text. Paragraphs are
-- separated by a blank line. Keep this in step with the README.
GUIDE_PAGES = {
    {
        title = "What's new",
        -- One line each, joined once (a long chain of .. nests too deep for Lua).
        text = table.concat({
            H("New in 1.60.1.31: enchant targets") .. "\n\n",
            B .. "Right-click an enchant's bar, Enchant target, to pick the item it goes on; each click enchants it. Optionally BarTab answers the replace and bind questions.\n",
            B .. "Recipes in Inactive show as one bar per recipe, and a stop rule now keeps a recipe tracked until it's reached.\n",
            B .. "Fixes: Cooking bars clear at 300, multi-crafts the game cut short carry on, and the BarTab window no longer starts in a corner.\n\n",
            H("New in 1.60.1.30: skill goals that finish the job") .. "\n\n",
            B .. "\"Make until I reach...\": Shift-click crafts all your materials allow and stops at the level; the last point is made one craft at a time.\n",
            B .. "Recipe names line up: gray recipes get a gray dash, and ones whose color isn't known yet a blank space.\n",
            B .. "Hovering a bar notes the skill-up colors of all its profession's tracked recipes.\n\n",
            H("New in 1.60.1.29: a sound for each craft you gather toward") .. "\n\n",
            B .. "\"Sound when I can make another\" (Features tab) plays when what you gather makes one more of something your bars need, like 6 Heavy Leather for a Thick Leather.\n",
            B .. "BarTab's tooltips have a solid background.\n",
            B .. "Changing a one-craft recipe to \"Make until I have...\" keeps its place in your list.\n\n",
            H("New in 1.60.1.28: Make until I have..., and crafts for quests") .. "\n\n",
            B .. "A quest that wants items you can make offers to track them; the BarTab icon in the quest log tracks any it missed.\n",
            B .. "\"Make until I have...\" bars show what you can make, what waits on a vendor item, the next craft's progress and craft marks.\n",
            B .. "Their tooltip lists ingredients for every craft still to go.\n\n",
            H("New in 1.60.1.27: whole recipes, bank characters and cooldowns") .. "\n\n",
            B .. "Tracking a recipe tracks all of it; right-click its bar to watch just one ingredient.\n",
            B .. "Choose a bank character (Characters settings) for materials and recipes nobody needs.\n",
            B .. "BarTab buttons at the bank and mailbox open its windows whenever there's something to do.\n",
            B .. C("/bartab cooldowns") .. " lists profession cooldowns on all your characters; a login line says what's ready.\n",
            B .. "Posting an auction that your crafts still need asks first.\n\n",
            H("New in 1.60.1.26: tidier drop counts and tooltips") .. "\n\n",
            B .. "In " .. C("/bartab drops") .. ", fishing is grouped by zone and subzone; click a heading to fold it, or tick Collapse all.\n",
            B .. "Vein and herb tooltips are narrower: each drop chance is on its own line.\n\n",
            H("New in 1.60.1.25: features tab and tool offers") .. "\n\n",
            B .. "A Features tab in the settings turns each optional feature on or off.\n",
            B .. "A vendor selling a profession tool you need and don't have offers to buy it.\n",
            B .. "\"Make until I have...\" bars now alert when you can make the rest.\n\n",
            H("New in 1.60.1.24: fewer clicks") .. "\n\n",
            B .. "The sell, mail and put-away windows stay closed when everything on them is something you've unticked.\n",
            B .. "The craft key needs fewer presses, and Untrack on a recipe bar removes the whole recipe.\n\n",
            H("New in 1.60.1.23: drop counts and fishing") .. "\n\n",
            B .. C("/bartab drops") .. " lists everything counted from gathering, looting and fishing, by category, search or character, with Reset buttons.\n",
            B .. "Fishing is counted by zone, subzone and pool, and fish are marked freshwater or saltwater.\n\n",
            H("New in 1.60.1.22: drop chances and where to get it") .. "\n\n",
            B .. "Hovering a vein shows the chance of each drop your bars need and about how many more veins it'll take; creatures you've looted show what they dropped for you.\n",
            B .. "A bar's tooltip lists where its material comes from, best first. " .. C("/bartab drops reset") .. " forgets the counts.\n\n",
            H("New in 1.60.1.21: nodes, sounds and asking your alts") .. "\n\n",
            B .. "Hover an ore vein or herb in the world to see what your bars need of what it drops.\n",
            B .. "Right-click a recipe in your profession window to ask another character to craft it.\n",
            B .. "An optional sound when you reach a station you can craft at (Settings > Crafting), and a gray tag naming vendor items a bar still needs.\n\n",
            H("New in 1.60.1.20: craft requests and crafting stations") .. "\n\n",
            B .. C("/bartab request") .. " lists what your other characters can craft; ask one to make something, and they get a bar for it and mail it when made. Each character shows what waits on them; hover a name for details.\n",
            B .. "A bar gets a glowing gold border when a click would craft it where you stand, and names a missing station or tool (\"Anvil\") in red; the tooltip lists each requirement.\n",
            B .. "Right-click the minimap button for a menu of BarTab's windows.\n\n",
            H("New in 1.60.1.19: craft priority") .. "\n\n",
            B .. "Recipes sharing a material get it in priority order; tooltips show where each stands. Right-click a bar for More > Change priority, or " .. C("/bartab priority") .. " for the full list.\n",
            B .. "What a higher-priority recipe holds shows striped on the bar; right-click for \"Craft anyway\". \"Crafts you can make now go first\" is in Crafting settings.\n\n",
            H("New in 1.60.1.18: the restock window") .. "\n\n",
            B .. C("/bartab restock") .. " (or \"Restock list...\" on the Crafting heading's right-click menu) opens a window of what your bars are short of and where to get it, with Ask... and auction house Search buttons. It updates as your bags change.\n",
            B .. "Putting away into a full bank reports only what went in.\n\n",
            H("New in 1.60.1.17: restocking") .. "\n\n",
            B .. C("/bartab restock") .. " lists what your bars are short of and where to get it: your bank, your other characters, making it, gathering it, a vendor or the auction house.\n",
            B .. C("/bartab ask") .. " asks your other characters for what they have; they're offered it at their next mailbox or bank.\n",
            B .. "Tidier right-click menus, with Rules, Track more and More submenus.\n\n",
            H("New in 1.60.1.16: where your crafts go") .. "\n\n",
            B .. "At a vendor, BarTab offers to sell skill-up crafts nothing needs (" .. C("/bartab sell") .. "): common quality only unless you ask, with \"Keep a stack of each\".\n",
            B .. "Crafted greens go to your character with Enchanting, in the mail window.\n",
            B .. "The mail window remembers what you untick; \"Mail all\" is for that time only.\n\n",
            H("New in 1.60.1.15: mail and bank, both ways") .. "\n\n",
            B .. "At a mailbox, BarTab offers to take everything from letters your other characters sent with BarTab (" .. C("/bartab mail take") .. ").\n",
            B .. "At the bank, it offers to put away materials none of your bars use; the take-out and put-away windows let you untick items (remembered) or change amounts.\n",
            B .. "\"Until I reach a skill level...\" resizes a recipe's bars and counts them down as you skill up. BarTab warns when your bags are nearly full.\n\n",
            H("New in 1.60.1.14: your characters, your way") .. "\n\n",
            B .. "A Characters tab in the settings, with per-character choices marked \"(this character)\".\n",
            B .. "The mail window lets you untick items and change amounts, and offers recipes to the character who can learn them; the bank offers what your other characters need.\n",
            B .. C("/bartab session") .. " sums up what you've crafted, gathered and spent; right-click a recipe in the profession window for \"Track in BarTab\".\n\n",
            H("New in 1.60.1.13: smarter sharing") .. "\n\n",
            B .. "One bar per recipe is the default layout; tracking a new recipe ticks every ingredient but vials and thread.\n",
            B .. "Your other characters' needs go one step down (Copper Ore for the Copper Bar they can smelt), and you keep what you'd smelt yourself.\n",
            B .. "Recipe bars share what you carry in list order, like ingredient bars.\n\n",
            H("New in 1.60.1.12: whole recipes") .. "\n\n",
            B .. "Right-click a recipe bar for \"Track more\".\n",
            B .. "Your other characters' needs count every ingredient of their tracked recipes, bars or not.\n",
            B .. "Making materials first says what's still missing; mail sends one stack per item where it can.\n\n",
            H("New in 1.60.1.11: bar layouts") .. "\n\n",
            B .. "Right-click a profession's heading to show its recipes as one bar per ingredient, per material (" .. C("Peacebloom 2 / 3") .. ") or per recipe (" .. C("Minor Mana Potion: 1 / 3 materials") .. "). Alt-click a material bar to craft everything that's ready.\n",
            B .. "Vendor-bought ingredients (vials, thread) are left off recipe bars; BarTab still buys them for you.\n",
            B .. "\"Send letters in one press\" (Characters settings): Mail sends the first letter, your craft key each one after. \"Mail all I have of each\" sends everything spare.\n\n",
            H("New in 1.60.1.10: shopping for your other characters") .. "\n\n",
            B .. "Tick \"Show what my other characters need\" (Characters settings) for bars of what your other characters' bars are short of and this character can get (" .. C("Copper Ore for [Alt]") .. "). At login, BarTab says what you're already carrying for them; mail it at a mailbox.\n",
            B .. "The profit window fills itself in while item details arrive, and says whose gathering skill makes a material free (" .. C("from [Alt]'s Mining") .. ").\n\n",
            H("New in 1.60.1.9: your other characters") .. "\n\n",
            B .. "The profit window includes recipes your other characters know (marked with who), counts their gathering skills, and has a Profession dropdown for any profession your characters know.\n",
            B .. "\"Missing\" messages and bar tooltips say which character can make a material and who has some.\n",
            B .. "At a mailbox, BarTab offers to mail your other characters what their bars need and you have spare (" .. C("/bartab mail") .. ").\n",
            B .. "The profit and what-to-craft-next lists update as soon as you change a setting.\n\n",
            H("New in 1.60.1.8") .. "\n\n",
            B .. "This guide (" .. C("/bartab guide") .. "), with a section for each part of BarTab.\n",
            B .. "Recipe difficulty next to bar names: the profession window's skill-up arrows, or the name in the recipe's color (Display settings).\n",
            B .. "The profession window's Track Recipe checkbox can track the recipe in BarTab instead of the game's own tracking (Recipes settings).\n",
            B .. "\"Only buy for crafts your bars cover\" counts what chain crafting could make, too, so the vendor offers thread for the whole batch.\n\n",
            H("New in 1.60.1.7") .. "\n\n",
            B .. "Chain crafting: a click makes missing materials first, then the recipe.\n",
            B .. "A lighter \"could make\" stretch on material bars, with an alert when your bags hold enough for the rest.\n",
            B .. "Bank withdraw, and a Shopping tab in the settings.\n\n",
            "The full list of changes is in CHANGELOG.md in the addon's folder.",
        }),
    },
    {
        title = "Getting started",
        text = "BarTab shows what you're collecting as progress bars in the objective tracker, in two sections:\n\n"
            .. B .. H("BarTab: Crafting") .. " - materials, usually tied to a recipe you can craft straight from the bar. One subsection per profession, then Other and Inactive.\n"
            .. B .. H("BarTab: Items") .. " - fill-up items like Waylaid Crates, and anything else you're collecting.\n\n"
            .. H("Your first bar") .. "\n\n"
            .. "Open a profession, select a recipe, and click the BarTab button beside the favorite star. Choose Track this recipe (every ingredient, one craft), or Track with settings... to set its crafts and rules in one window. Right-click the bar to watch just one ingredient, such as the rare drop you're waiting on.\n\n"
            .. "You can also Alt-Shift-click any item (in your bags, the bank, chat links or loot) to track it, or type " .. C("/bartab track Light Leather 20") .. ".\n\n"
            .. H("Getting help") .. "\n\n"
            .. C("/bartab help") .. " gives quick tips in chat; this guide has the details. Settings are in " .. C("/bartab config") .. ", the minimap button, or Options > AddOns > BarTab. Right-click the minimap button for a menu of the guide and BarTab's windows (restock, asks, craft requests, priority, profit and more).",
    },
    {
        title = "Reading a bar",
        text = "A recipe bar is headed with what you're making and counts one of its materials: " .. C("Hillman's Cloak") .. ", " .. C("3 / 5 Heavy Leather | Crafts: 0") .. ".\n\n"
            .. B .. "Blue blocks are crafts you can make now; orange blocks are crafts held back by another ingredient. A line marks where each craft ends.\n"
            .. B .. "A lighter stretch after what you have shows how much more the materials in your bags could make (Heavy Leather that could become Thick Leather, for example).\n"
            .. B .. "Arrows by the name show the recipe's difficulty, like the profession window: three for orange, two for yellow, one for green.\n"
            .. B .. "A bar gets a glowing gold border when a click would craft it where you stand: you have the materials (or can make them first, like smelting the bars for a belt) and you're by the station it needs. One missing a station or tool (an anvil, a forge, a hammer) names it in red on its right end (and one waiting only on vendor items, like thread, names them in gray); the tooltip lists each requirement, red if you're not by it, blue if you are. A chain makes what it can where you are (the bars, at the forge) and stops until you're at the anvil. For a sound when you reach a station you can craft at, tick \"Sound when I reach a station I can craft at\" in Settings > Crafting and pick one. Turn the border off there too (\"Glowing border around bars you can craft right here\").\n"
            .. B .. "\"Make until I have...\" bars count what the recipe makes instead, with a lighter stretch for what your materials would make.\n\n"
            .. H("The tooltip") .. "\n\n"
            .. "Hover a bar for the recipe's whole shopping list, your bank and alt counts, what you've gained this session and how fast, how long the crafts will take, and what each click will do.\n\n"
            .. "Hovering an item you track anywhere in the game adds a line like " .. C("BarTab: 4/5 for Hillman's Cloak") .. ". Hovering an ore vein or herb in the world does the same for what it drops, with the chance of each and about how many more nodes you need (from published rates at first, then from what you gather), or says none of your bars need it. Creatures you've looted do the same, from what they've dropped for you (skinning counted apart). Fishing counts what you catch by zone and subzone (and by pool, if you hovered one before casting), and marks each fish freshwater or saltwater; pools show it when hovered. A bar's tooltip turns it around: where its material drops, best first. " .. C("/bartab drops") .. " shows everything counted, by category, search or character, with Reset buttons.",
    },
    {
        title = "Crafting from bars",
        text = "Click a recipe bar to craft, even with the profession window closed (BarTab loads the profession quietly when you hover a bar).\n\n"
            .. B .. C("Click") .. ": craft 1.\n"
            .. B .. C("Shift-click") .. ": craft as many as fit the bar.\n"
            .. B .. C("Alt-click") .. ": craft all you can.\n\n"
            .. "Change what each click does in the settings (Crafting tab). " .. C("/bartab craft") .. ", or a key binding (Key Bindings > AddOns), crafts the next bar that's ready.\n\n"
            .. H("Bar layouts") .. "\n\n"
            .. "By default each tracked recipe gets one bar, " .. C("Minor Mana Potion: 1 / 3 materials") .. ", filling as you gather any of its ingredients (1 Peacebloom of 1 Peacebloom and 2 Earthroot is a third). Blue is what you can craft now, orange whole crafts waiting on another ingredient. Hover it for each ingredient; click it as you would the recipe's own bars. Right-click a profession's heading to show a bar per ingredient instead, or one per material; the Recipe bars button (Display settings) sets the default for every profession.\n\n"
            .. "Professions with many small recipes (alchemy, cooking) can show one bar per material: " .. C("Peacebloom 2 / 3") .. " for every tracked recipe that uses it. Right-click the profession's heading and choose Show bars, One bar per material. Blue is what your ready crafts would use, orange what's waiting on another ingredient. Click the bar to pick a recipe, Shift-click to craft the first one that's ready, Alt-click to craft everything that's ready.\n\n"
            .. "Ingredients you buy from vendors (vials, thread) get no bar and aren't counted on material or recipe bars; BarTab still buys them for you. Tick \"Show vendor-bought materials on recipe bars\" (Display settings) to see them.\n\n"
            .. H("Shared materials") .. "\n\n"
            .. "When several bars count the same material, it's shared out in list order, so the bar higher up claims it first. Ctrl-drag bars to reorder them, or change this in the settings.\n\n"
            .. H("Count down as you craft") .. "\n\n"
            .. "With Count down on (a bar's right-click menu, Rules; or a default in the settings), each craft takes one craft's worth off the recipe's bars, so the bar shows what's left to make.\n\n"
            .. H("Enchants") .. "\n\n"
            .. "Right-click an enchant's bar (" .. C("Enchant Bracer - Lesser Stamina") .. ") and choose Enchant target to pick the item it goes on: any item in your bags or equipped it fits, the equipped one marked. Each click then enchants that item; the tooltip says which. Leave it on None to click the item yourself.\n\n"
            .. B .. "Enchants go one per click: the game asks before each enchant onto an item that has one, and only your own click can answer. Enchanting crafts that make something (wands, rods, oils) batch as usual.\n"
            .. B .. "Tick \"Don't ask before replacing an enchant or binding the item\" (same menu) and BarTab answers those questions for you, for that recipe and only on your clicks.\n"
            .. B .. "Unequipped into your bags (or the other way round), the item is still found; sold or banked, the bar goes back to None and says so.",
    },
    {
        title = "Chain crafting",
        text = "When you click a recipe bar and you're short of a material one of your recipes makes, BarTab makes that first, then the recipe: " .. C("Making 2 Thick Leather first, then 1 Thick Leather Ammo Pouch") .. ".\n\n"
            .. B .. "It goes several steps deep: Medium Leather into Heavy, Heavy into Thick, then the Ammo Pouch.\n"
            .. B .. "It does one step at a time, waiting for each batch to finish. Click a bar again to stop after the current craft.\n"
            .. B .. "Only vendor items missing (thread, dye)? It makes the rest now and tells you what to buy; the vendor prompt offers it when you visit one.\n"
            .. B .. "Not enough for even one craft? It makes what it can toward the bar.\n"
            .. B .. "Nothing can be made? It says what's missing, one step down the chain: " .. C("missing Heavy Leather (10/24, to get)") .. ".\n\n"
            .. H("Settings (Crafting tab)") .. "\n\n"
            .. "Make materials first automatically, ask first with the steps, or only from a bar's right-click menu (" .. C("Craft N, making materials first") .. "). Tick \"Use my other professions too\" to let a chain switch profession, such as smelting bars with Mining for Blacksmithing. Open each profession once so BarTab knows its recipes.",
    },
    {
        title = "Goals and rules",
        text = H("Make until I have...") .. "\n\n"
            .. "Crafts a recipe until you have a set number of what it makes (" .. C("/bartab make 52") .. ", or Goals on the BarTab button). The bar counts what you're making; clicks craft only what's still missing, and a batch stops at the target.\n\n"
            .. H("Make until I reach...") .. "\n\n"
            .. "Levels a profession to a skill level. The bars are sized at one craft per skill point still needed, shrink only when a craft gives you a point, and clear when you get there.\n\n"
            .. H("On a bar's right-click menu") .. "\n\n"
            .. B .. C("Crafts") .. ": size the recipe's bars for 1, 5 or 10 crafts, the crafts to your next skill tier, a full stack, all of a material you have, or any number. It also switches a recipe between ingredient bars, a goal for what it makes, and a skill level.\n"
            .. B .. C("Rules > After crafting") .. ": keep the bars, move them to Inactive, or untrack them once you've crafted the recipe.\n"
            .. B .. C("Rules > Stop tracking") .. ": untrack at a skill level, or when the recipe turns yellow, green or gray (optionally asking first).\n\n"
            .. H("Training reminders") .. "\n\n"
            .. "BarTab tells you when a profession reaches its limit (75, 150, 225) and which rank to learn next, and the skill on its heading turns orange until you train. Trainers you visit are remembered, and BarTab lets you know when recipes you couldn't learn there yet come within reach.",
    },
    {
        title = "Profit and leveling",
        text = H("The profit window") .. "\n\n"
            .. C("/bartab profit") .. " (or Profit calculator on the BarTab button), with a profession open, lists what each of its recipes earns: sold to a vendor, or at the auction house after its cut, whichever pays more.\n\n"
            .. B .. "Choose how to count materials you have (free, at auction price, or at vendor price), and materials you're missing (buy them, buy or make them when cheaper, or leave those recipes out).\n"
            .. B .. "Items from your gathering skills (leather you can skin, ore, herbs) can count as free.\n"
            .. B .. "Sort by profit per craft, per hour, or in total for what you can make now.\n"
            .. B .. "Hover a row for its cost breakdown; click to show the recipe; Shift-click to search for it at the auction house; right-click to track it, or to count one of its materials as your own or as bought.\n\n"
            .. "Auction prices come from your auction addon, if you use one, as of your last scan.\n\n"
            .. H("Your other characters") .. "\n\n"
            .. "With \"Include my other characters\" ticked, the list adds recipes your other characters know, marked with who knows them, and counts their gathering skills too. The Profession dropdown shows any profession your characters know, not just the open one. BarTab learns a character's recipes when you open their professions.\n\n"
            .. H("What to craft next") .. "\n\n"
            .. C("/bartab next") .. " ranks your recipes by what a skill point costs after selling what you make (or by how long a point takes). Recipe colors give the odds of a point: orange every craft, yellow about 3 in 4, green about 1 in 4.",
    },
    {
        title = "Shopping",
        text = H("Vendors") .. "\n\n"
            .. "At a vendor that sells something your Crafting bars are short of (thread, dye, vials), BarTab lists it with the cost and offers to buy it. It never spends more than your per-visit limit (1g unless you change it). Untick \"Buy materials at vendors\" (a bar's right-click menu, Rules) to leave that recipe out. A vendor selling a tool one of your professions needs that you don't have (a Blacksmith Hammer, a Mining Pick, a fishing pole) offers to buy it, with \"Don't ask again\".\n\n"
            .. H("Your bank") .. "\n\n"
            .. "At your bank, BarTab offers to take out what your bars are short of, moving only as much as you need. " .. C("/bartab bank") .. " asks again while the bank is open.\n\n"
            .. "Then it offers to put away crafting materials none of your bars use (ore, herbs, cloth, leather, parts), leaving anything your other characters need and vendor-bought things like thread. " .. C("/bartab bank put") .. " offers again. You can set it to ask, do it automatically, or stay off for each character (Shopping settings).\n\n"
            .. H("Your other characters") .. "\n\n"
            .. "At a mailbox, BarTab offers to mail your other characters (same realm and faction) what their bars are short of and you have spare after your own bars' goals: ore for your blacksmith, leather for your leatherworker. It sends exact amounts, one letter per character; you click Send on each. Tick \"Send letters in one press\" (Characters settings) and clicking Mail sends the first letter, and your BarTab craft key sends each one after (the game needs a click or key press per letter). " .. C("/bartab mail") .. " asks again. Their needs come from their bars and their last saved bags and bank.\n\n"
            .. "On the character the letters went to, BarTab offers to take everything from BarTab letters at the mailbox, or takes it automatically (Characters settings). It only opens letters your own characters sent with BarTab; other mail is left alone. " .. C("/bartab mail take") .. " takes them now.\n\n"
            .. "Tick \"Show what my other characters need\" (Characters settings; each character has its own choice) for a " .. H("For your other characters") .. " subsection under BarTab: Crafting: a bar per material their bars are short of (" .. C("Copper Ore for [Alt]") .. "), filling as you gather, after your own bars take what they need.\n\n"
            .. H("The auction house") .. "\n\n"
            .. "A BarTab tab on the auction house's right edge opens a list of what your bars are short of, each with a Search button.\n\n"
            .. "All of these can ask first, act automatically, or be turned off in the settings (Shopping and Characters tabs).",
    },
    {
        title = "Fill-up items",
        text = "Fill-up items like Waylaid Crates are added to BarTab: Items when they reach your bags, with one bar per bundle the crate accepts (" .. C("20 Light Leather") .. ", " .. C("40 Linen Cloth") .. ").\n\n"
            .. B .. "Split stacks are combined for you.\n"
            .. B .. "When a bar says Ready, click it to fill the crate (not in combat).\n"
            .. B .. C("Focus on") .. " (right-click) shows just one bundle.\n"
            .. B .. C("/bartab item Waylaid Crate") .. " adds one by hand.\n\n"
            .. "Alt-Shift-click anything else (a potion, a reagent) to collect it here with a goal.",
    },
    {
        title = "Managing bars",
        text = H("Menus") .. "\n\n"
            .. B .. "Right-click a bar: craft making materials first, Open recipe, Crafts, Rules (after crafting, stop tracking, count down, buy at vendors), Track more (how to make a material), Watch just one ingredient, Move to Inactive, More (share, Change priority, and assigning a plain material bar to the selected recipe) and Untrack. Priority is the order recipes get shared materials in, across sections (with \"Crafts you can make now go first\" in Crafting settings, those come first); Change priority > Show the full list... (or the Crafting heading's menu, or " .. C("/bartab priority") .. ") lists every craft in order with Up and Down buttons.\n"
            .. B .. "Right-click the Crafting heading for the restock list, the craft priority list and craft requests (" .. C("/bartab request") .. ": ask your other characters to craft something; they get bars for it and mail it when made; or right-click a recipe in your profession window for \"Ask ... to craft this\"). Each character in its list shows what waits on them, such as \"2 craft requests, 1 ask\"; hover a name for the details, both ways. All your other characters are listed (scroll for more); one without a known crafting profession says so. At login, chat says who else has crafts or asks waiting on them.\n"
            .. B .. "Right-click a heading: open the profession, Show bars (per ingredient, material or recipe), move all to Inactive, share, untrack all.\n"
            .. B .. "Ctrl-drag a bar to reorder; Ctrl-click a recipe bar to open its recipe.\n\n"
            .. H("Undo") .. "\n\n"
            .. "Bars removed by a rule, a goal or Untrack are remembered. " .. C("/bartab undo") .. " brings back the last ones, " .. C("/bartab undo list") .. " shows the last 10, and the BarTab button has Recently removed too.\n\n"
            .. H("Characters and sharing") .. "\n\n"
            .. "Each character has its own bars, and BarTab remembers what each one has and can make: \"missing\" messages name the character who can make a material or has some, and at a mailbox BarTab offers to mail them what their bars need. " .. C("/bartab copy <character>") .. " copies another character's; " .. C("/bartab share") .. " and " .. C("/bartab import") .. " pass bars as text to a friend or another account.\n\n"
            .. H("Its own window") .. "\n\n"
            .. "If another addon hides the objective tracker, BarTab shows its sections in its own window (" .. C("/bartab window") .. ").",
    },
    {
        title = "Settings",
        text = C("/bartab config") .. ", the minimap button, or Options > AddOns > BarTab. Hover any setting for a full description.\n\n"
            .. B .. H("General") .. ": which sections show, bank and alt counts, the minimap button, alerts, reset, share and import.\n"
            .. B .. H("Crafting") .. ": what each click does, making materials first, count down, shared materials.\n"
            .. B .. H("Shopping") .. ": vendors, the bank, the mailbox, the auction house tab.\n"
            .. B .. H("Recipes") .. ": recipe list check marks, training reminders, Track Recipe in BarTab, favorites, appearances.\n"
            .. B .. H("Items") .. ": fill-up item tracking, stack combining.\n"
            .. B .. H("Display") .. ": bar size and text, color sets (color-blind friendly), recipe difficulty marks, tooltip lines, BarTab's own window.\n"
            .. B .. H("Features") .. ": every optional feature in one list, each with an on/off switch (the border, tags, stripes, tooltip lines, drop counting, alerts, tool offers, login notes and more).",
    },
    {
        title = "Commands",
        text = "Every command starts with " .. C("/bartab") .. " or " .. C("/btab") .. ".\n\n"
            .. B .. C("help [topic]") .. " - quick tips: crafting, goals, profit, shopping, items, bars\n"
            .. B .. C("guide") .. " - this guide\n"
            .. B .. C("config") .. " - settings\n"
            .. B .. C("track <item> [max]") .. " - track an item\n"
            .. B .. C("assign") .. " - track the whole recipe selected in the profession window\n"
            .. B .. C("make <count>") .. " - craft the selected recipe until you have that many\n"
            .. B .. C("craft") .. " - craft the next ready bar\n"
            .. B .. C("profit") .. " / " .. C("next") .. " - the profit window / what to craft next\n"
            .. B .. C("bank") .. " - offer again to take materials out of the bank\n"
            .. B .. C("mail") .. " - offer again to mail your other characters what their bars need\n"
            .. B .. C("undo [list | number]") .. " - bring back removed bars\n"
            .. B .. C("untrack <name>") .. ", " .. C("unassign <name>") .. " - by name\n"
            .. B .. C("copy <character>") .. ", " .. C("share") .. ", " .. C("import") .. " - copy and share bars\n"
            .. B .. C("favorites") .. ", " .. C("trainer") .. ", " .. C("appearances on|off") .. " - more ways to track recipes\n"
            .. B .. C("item <name>") .. ", " .. C("autoitems on|off") .. " - fill-up items\n"
            .. B .. C("window") .. " - BarTab's own window\n"
            .. B .. C("refresh") .. ", " .. C("errors") .. " - if the tracker stops updating, and for bug reports",
    },
}

GUIDE_WIDTH, GUIDE_HEIGHT, GUIDE_NAV = 700, 500, 170

function CreateGuideWindow()
    local ok, frame = pcall(CreateBarTabWindow, "BarTabGuideFrame")
    if not ok or not frame then
        frame = CreateFrame("Frame", "BarTabGuideFrame", UIParent, "BackdropTemplate")
        if frame.SetBackdrop then
            frame:SetBackdrop({
                bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                tile = true, tileSize = 32, edgeSize = 32,
                insets = { left = 11, right = 12, top = 12, bottom = 11 },
            })
        end
        local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -4, -4)
    end
    frame:SetSize(GUIDE_WIDTH, GUIDE_HEIGHT)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetClampedToScreen(true)
    tinsert(UISpecialFrames, "BarTabGuideFrame") -- Escape closes it

    frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.title:SetPoint("TOP", 0, -6)
    frame.title:SetText("BarTab: user's guide")

    -- The page list on the left.
    frame.navButtons = {}
    for index, page in ipairs(GUIDE_PAGES) do
        local button = CreateFrame("Button", nil, frame)
        button:SetSize(GUIDE_NAV - 16, 22)
        button:SetPoint("TOPLEFT", 12, -32 - (index - 1) * 24)
        button.text = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        button.text:SetPoint("LEFT", 8, 0)
        button.text:SetText(page.title)
        button.selected = button:CreateTexture(nil, "BACKGROUND")
        button.selected:SetAllPoints()
        button.selected:SetColorTexture(1, 0.82, 0, 0.18)
        button.selected:Hide()
        local highlight = button:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetColorTexture(1, 1, 1, 0.08)
        button:SetScript("OnClick", function() ShowGuidePage(index) end)
        frame.navButtons[index] = button
    end
    local divider = frame:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(1, 0.82, 0, 0.3)
    divider:SetWidth(1)
    divider:SetPoint("TOPLEFT", GUIDE_NAV, -30)
    divider:SetPoint("BOTTOMLEFT", GUIDE_NAV, 12)

    -- The page itself, scrolling.
    local scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", GUIDE_NAV + 12, -32)
    scroll:SetPoint("BOTTOMRIGHT", -32, 14)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(GUIDE_WIDTH - GUIDE_NAV - 56, 10)
    scroll:SetScrollChild(child)
    frame.page = child:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.page:SetPoint("TOPLEFT", 0, 0)
    frame.page:SetWidth(GUIDE_WIDTH - GUIDE_NAV - 60)
    frame.page:SetJustifyH("LEFT")
    frame.page:SetJustifyV("TOP")
    if frame.page.SetSpacing then frame.page:SetSpacing(3) end
    frame.scroll, frame.child = scroll, child

    frame:Hide()
    return frame
end

function ShowGuidePage(index)
    local frame = guideWindow
    if not frame then return end
    local page = GUIDE_PAGES[index] or GUIDE_PAGES[1]
    for i, button in ipairs(frame.navButtons) do
        button.selected:SetShown(i == index)
        button.text:SetFontObject(i == index and "GameFontHighlight" or "GameFontNormal")
    end
    frame.page:SetText(page.text)
    frame.child:SetHeight(math.max(10, (frame.page:GetStringHeight() or 0) + 12))
    if frame.scroll.SetVerticalScroll then frame.scroll:SetVerticalScroll(0) end
    settings.guidePage = index
end

-- topic: a page title (or the start of one), e.g. /bartab guide chain.
function ShowGuide(topic)
    guideWindow = guideWindow or CreateGuideWindow()
    local index = settings.guidePage or 1
    if topic and topic ~= "" then
        local wanted = string.lower(topic)
        for i, page in ipairs(GUIDE_PAGES) do
            if string.lower(page.title):find(wanted, 1, true) then index = i break end
        end
    end
    guideWindow:Show()
    guideWindow:Raise()
    ShowGuidePage(index)
end

-- At login: a line about the guide on first install, and after an update
-- (opening on What's new); every login only with settings.loginTip.
function ShowLoginTip()
    local version = ADDON_VERSION
    if C_AddOns and C_AddOns.GetAddOnMetadata then
        version = C_AddOns.GetAddOnMetadata("BarTab", "Version") or version
    elseif GetAddOnMetadata then
        version = GetAddOnMetadata("BarTab", "Version") or version
    end
    local seen = settings.guideSeenVersion
    -- New here: no saved settings at all when BarTab loaded (someone who
    -- used BarTab before the guide existed gets the update line instead).
    if not seen and brandNewInstall then
        Print("New here? Type " .. C("/bartab guide") .. " for the user's guide, or " .. C("/bartab help") .. " for quick tips.")
        settings.guidePage = 2 -- Getting started
        C_Timer.After(3, function() Safe("first run", AskFirstRunSetup)() end)
    elseif version and seen ~= version then
        Print("Updated to " .. version .. ". Type " .. C("/bartab guide") .. " to see what's new.")
        settings.guidePage = 1 -- What's new
    elseif settings.loginTip then
        Print("Type " .. C("/bartab guide") .. " for the user's guide, or " .. C("/bartab help") .. " for quick tips.")
    end
    settings.guideSeenVersion = version or seen or "?"
end

-- The first time BarTab loads (no saved settings yet): start with
-- everything, or just the crafting bars? The same as the Features tab's two
-- buttons, asked once.
function AskFirstRunSetup()
    if settings.firstRunAsked or not (StaticPopupDialogs and StaticPopup_Show) then return end
    settings.firstRunAsked = true
    StaticPopupDialogs.BARTAB_FIRST_RUN = StaticPopupDialogs.BARTAB_FIRST_RUN or {
        text = "Welcome to BarTab!\n\nStart with everything (alerts, tooltip lines, drop counts, and help at vendors, the bank and the mailbox), or just the crafting bars?\n\nYou can change this any time on the Features tab of /bartab config.",
        button1 = "Everything",
        button2 = "Just the bars",
        OnAccept = function()
            Print("Everything's on. The Features tab of " .. C("/bartab config") .. " turns any of it off.")
        end,
        OnCancel = function(_, _, reason)
            if reason == "clicked" then SetCraftingBarsOnly(true) end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        noCancelOnEscape = true, -- Escape: leave everything as it is
    }
    StaticPopup_Show("BARTAB_FIRST_RUN")
end
