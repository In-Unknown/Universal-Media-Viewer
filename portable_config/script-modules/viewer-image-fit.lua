-- Dimensions are physical pixels in display orientation.
local M = {}
function M.limit(pixels)
    return pixels and pixels > 0 and math.floor(pixels * 9 / 10) or nil
end
function M.edge(width, height, limit_x, limit_y)
    if width * 9 > height * 20 and limit_x and width > limit_x then return 'left' end
    if height * 9 > width * 20 and limit_y and height > limit_y then return 'top' end
end
function M.window(width, height, edge)
    if edge == 'left' then return 20/9, height, .70, .80 end
    if edge == 'top' then return 9/20, width * 20/9, .70, .80 end
    return width/height
end
return M
