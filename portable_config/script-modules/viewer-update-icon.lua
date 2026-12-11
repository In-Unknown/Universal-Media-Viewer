-- Use the same filled SVG path in every viewer, rendered at native UI scale.
local file=assert(io.open(assert(mp.find_config_file('icons/update-download.svg')),'rb'))
local svg=file:read('*a');file:close()
local path=assert(svg:match('<path[^>]- d="([^"]+)"'),'Download SVG path missing')
path=path:gsub('[MLCZ]',{M='m',L='l',C='b',Z=''})
local M={}
function M.draw(a,x,y,size,color)
    a:new_event();a:pos(x-size/2,y-size/2);a:an(7)
    a:append(string.format('{\\bord0\\shad0\\1c&H%s&\\fscx%g\\fscy%g\\p1}%s{\\p0\\fscx100\\fscy100}',
        color,size/24*100,size/24*100,path))
end
return M
