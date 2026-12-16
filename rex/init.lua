local floating_lazygit = require("floating_lazygit")
local eye_care = require("eye_care")

floating_lazygit.register()
eye_care.register()

rex.bind("alt+cmd+g", "floating_lazygit")
