-- Key binds for Synapse. Paste them into ~/.config/hypr/bindings.lua, then run: hyprctl reload
-- They take SUPER+M and SUPER+SHIFT+M from Omarchy's defaults.

-- Speak and pick a screenshot, then check it in the box.
o.rebind("SUPER + M", "Synapse: capture", "synapse capture")
-- The same, but it is sent without the box, on Enter or after 10 s of silence.
o.rebind("SUPER + SHIFT + M", "Synapse: capture and send directly", "synapse capture --direct")

-- Active only during a capture. Synapse switches it on and off.
hl.define_submap("synapse", function()
  o.bind("RETURN", "Synapse: no image, or stop recording", "synapse capture key enter")
  o.bind("ESCAPE", "Synapse: cancel", "synapse capture key escape")
  o.bind("CTRL + V", "Synapse: use the clipboard", "synapse capture key paste")
  -- Spare key: gives the normal keys back even if Synapse is gone.
  hl.bind("SUPER + SHIFT + ESCAPE", hl.dsp.submap("reset"), { description = "Synapse: reset keys" })
end)
