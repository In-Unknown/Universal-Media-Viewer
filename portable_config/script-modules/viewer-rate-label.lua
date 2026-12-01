-- Keep the displayed precision; when the label exceeds its caller's pixel budget,
-- show the base-ten order without suggesting that its mantissa is exact.
local superscript={['-']='⁻',['0']='⁰',['1']='¹',['2']='²',['3']='³',['4']='⁴',
                   ['5']='⁵',['6']='⁶',['7']='⁷',['8']='⁸',['9']='⁹'}
return function(value, prefix, suffix, budget, measure, style, integer_decimal)
    local number=string.format(integer_decimal and value%1==0 and '%.1f' or '%g',value)
    local first,rest,exp=number:match('^(%d+)%.?(%d*)e([+-]?%d+)$')
    if exp then
        local digits=first..rest
        local point=#first+tonumber(exp)
        if point<=0 then number='0.'..string.rep('0',-point)..digits
        elseif point>=#digits then number=digits..string.rep('0',point-#digits)
        else number=digits:sub(1,point)..'.'..digits:sub(point+1) end
    end
    local full=prefix..number..suffix
    if budget==nil or measure(full,style)<=budget or value<=0 then return full end
    -- Extract the exponent from a normalized positive value. This also handles
    -- decimals such as 0.0025 that %g does not put in scientific notation.
    local order=math.floor(math.log10(value))
    if value<10^order then order=order-1
    elseif value>=10^(order+1) then order=order+1 end
    return prefix..'10'..tostring(order):gsub('.',superscript)..suffix
end
