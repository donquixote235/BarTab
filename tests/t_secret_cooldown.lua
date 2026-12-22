-- In combat the game can return cooldowns as secret values that addons may
-- not compare (they are numbers, but comparing one is an error); the
-- cooldown is then unknown for now.
local secret = 4242.5 -- stands in for a secret number
function issecretvalue(v) return v == secret end
C_Spell = { GetSpellCooldown = function() return { startTime = secret, duration = secret } end }
print("secret spell cooldown:", NS.RecipeCooldownLeft(18560))
C_Spell = { GetSpellCooldown = function() return { startTime = 0, duration = 0 } end }
print("ready:", NS.RecipeCooldownLeft(18560))
issecretvalue = nil
