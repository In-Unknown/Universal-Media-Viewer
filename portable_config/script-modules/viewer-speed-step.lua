-- Both controls step over the same source-track range as the core speed property.
local threshold, steps = .25, 120
return function(direction)
    if direction ~= 1 and direction ~= -1 then return end
    local speed = mp.get_property_number('speed', 1)
    local fps = mp.get_property_number('viewer-video-source-fps', 0)
    local sample_rate = mp.get_property_number('viewer-audio-source-rate', 0)
    local rate = math.max(fps, sample_rate)
    if rate > 1 / threshold and (speed < threshold or (speed == threshold and direction < 0)) then
        local minimum = 1 / rate
        local step = (threshold - minimum) / steps
        local position = (speed - minimum) / step
        -- For an off-grid speed, move to the next mark in the requested direction.
        local mark = direction > 0 and math.floor(position + 1e-8) + 1 or math.ceil(position - 1e-8) - 1
        mark = math.max(0, math.min(steps, mark))
        mp.set_property_number('speed', mark == steps and threshold or minimum + mark * step)
    elseif direction < 0 and speed > threshold then
        mp.set_property_number('speed', math.max(threshold, speed - threshold))
    else
        mp.commandv('no-osd', 'add', 'speed', direction * threshold)
    end
end
