local INVERT_ALPHA = false
local density, quality, landings = 1, "Balanced", true
local size, visibility = 1.10, 0.85
local Config
local function opacity(value)
    value = math.clamp(value * visibility * (Config.weatherPaintAlpha or 1), 0, 1)
    return INVERT_ALPHA and 1 - value or value
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer

if _G.WeatherCleanup then pcall(_G.WeatherCleanup) end

Config = {
    Enabled = true,
    Mode = "Rain",

    RAIN_COUNT = 60,
    RAIN_RADIUS = 60,
    RAIN_HEIGHT_MIN = 30,
    RAIN_HEIGHT_MAX = 120,
    RAIN_SPEED_MIN = 45,
    RAIN_SPEED_MAX = 75,
    RAIN_BASE_SPEED = 60,
    RAIN_LENGTH = 2,
    RAIN_ANGLE_X = 1,
    RAIN_ANGLE_Z = 3,

    SPLASH_DURATION = 0.45,
    SPLASH_SIZE = 1,
    SPLASH_SEGMENTS = 6,

    SNOW_COUNT = 150,
    SNOW_RADIUS = 180,
    SNOW_SPEED = 14.0,
    SNOW_HEIGHT_MIN = 20,
    SNOW_HEIGHT_MAX = 80,
    SNOW_DRIFT = 0.4,

    THUNDER_COUNT_MULT = 1.5,
    THUNDER_SPEED_MULT = 1.5,
    THUNDER_BOLT_MIN_INTERVAL = 3.5,
    THUNDER_BOLT_MAX_INTERVAL = 7.5,
    THUNDER_BOLT_HEIGHT = 145,
    THUNDER_BOLT_RADIUS = 140,
    THUNDER_FLASH_ENABLED = false,
    THUNDER_FLASH_DURATION = 0.25,
    THUNDER_FLASH_MAX_ALPHA = 0.11,

    GUST_ENABLED = true,
    GUST_AFFECTS_COUNT = true,
    GUST_MIN_INTERVAL = 3.0,
    GUST_MAX_INTERVAL = 7.0,
    GUST_MIN_DURATION = 2.0,
    GUST_MAX_DURATION = 6.0,
    GUST_DIRECTION_X = 15.0,
    GUST_DIRECTION_Z = 15.0,
    GUST_SPEED_MULT = 1.8,
    GUST_COUNT_MULT = 1.5,
    GUST_FADE_DURATION = 1.0,

    FIREFLY_COUNT = 30,
    FIREFLY_RADIUS = 26,

    MAX_RENDER_DISTANCE = 1000,
}

local OCCLUSION_INTERVAL = 0.085
local SNOW_OCCLUSION_INTERVAL = 0.19
local frameCenter, frameCamera
local elapsed, hidden = 0, false
local PI3 = math.pi / 3.0

local drops = {}
Config.spareRain = {}
local s_flakes = {}
local fireflies = {}
local activeBolts = {}
local nextBoltTimer = 0
local flashSquare = nil
local flashAge = -1
local lastCharacter = nil
local cleanupConnection

local gustActive = false
local gustTimer = 0
local gustNextTimer = 0
local gustElapsed = 0
local gustIntensity = 0
local gustDirX = 0
local gustDirZ = 0
local gustSpeedMul = 1.0
local gustCountMul = 1.0

local LinePool = {}
local CirclePool = {}
local TriPool = {}
local activeLines = 0
local activeCircles = 0
local activeTris = 0

local paletteMap = {}
local lineStyle, circleStyle, triStyle = {}, {}, {}
local function paint(item, style, color, alpha)
    color = paletteMap[color] or color
    if style.color ~= color then
        item.Color = color
        style.color = color
    end
    local value = math.floor(opacity(alpha) * 255 + 0.5)
    if style.alpha ~= value then
        item.Transparency = value / 255
        style.alpha = value
    end
    if not style.visible then
        item.Visible = true
        style.visible = true
    end
end

local function getLine()
    activeLines = activeLines + 1
    local l = LinePool[activeLines]
    if not l then
        l = Drawing.new("Line")
        LinePool[activeLines] = l
        lineStyle[activeLines] = {}
    end
    return l
end

local function getCircle()
    activeCircles = activeCircles + 1
    local c = CirclePool[activeCircles]
    if not c then
        c = Drawing.new("Circle")
        c.NumSides = 12
        c.Filled = true
        c.Thickness = 1
        circleStyle[activeCircles] = {}
        CirclePool[activeCircles] = c
    end
    return c
end

local function getTri()
    activeTris = activeTris + 1
    local t = TriPool[activeTris]
    if not t then
        t = Drawing.new("Triangle")
        t.Filled = true
        triStyle[activeTris] = {}
        TriPool[activeTris] = t
    end
    return t
end

local function hideUnused(prevLines, prevCircles, prevTris)
    for i = activeLines + 1, prevLines do
        if LinePool[i] then
            LinePool[i].Visible = false
            lineStyle[i].visible = false
        end
    end
    for i = activeCircles + 1, prevCircles do
        if CirclePool[i] then
            CirclePool[i].Visible = false
            circleStyle[i].visible = false
        end
    end
    for i = activeTris + 1, prevTris do
        if TriPool[i] then
            TriPool[i].Visible = false
            triStyle[i].visible = false
        end
    end
end

local saveOnCleanup
_G.WeatherCleanup = function()
    Config.stopped = true
    if saveOnCleanup then pcall(saveOnCleanup) end
    pcall(function()
        if cleanupConnection then cleanupConnection:Disconnect() end
    end)
    pcall(function() UI.RemoveTab("Weather") end)
    for _, l in ipairs(LinePool) do pcall(function() l:Remove() end) end
    for _, c in ipairs(CirclePool) do pcall(function() c:Remove() end) end
    for _, t in ipairs(TriPool) do pcall(function() t:Remove() end) end
    for _, d in ipairs(drops) do
        if d.Line then pcall(function() d.Line:Remove() end) end
    end
    for _, line in ipairs(Config.spareRain) do pcall(function() line:Remove() end) end
    Config.spareRain = {}
    if flashSquare then pcall(function() flashSquare:Remove() end) end
    LinePool = {}
    CirclePool = {}
    TriPool = {}
    drops = {}
    s_flakes = {}
    fireflies = {}
    activeBolts = {}
    flashSquare = nil
    flashAge = -1
    gustActive = false
    gustTimer = 0
    gustNextTimer = 0
    gustElapsed = 0
    gustIntensity = 0
end

local occlusionParams = RaycastParams.new()
occlusionParams.FilterType = Enum.RaycastFilterType.Exclude
occlusionParams.FilterDescendantsInstances = {}
occlusionParams.IgnoreWater = true

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude
groundParams.FilterDescendantsInstances = {}
groundParams.IgnoreWater = true

local function randf(lo, hi)
    return lo + math.random() * (hi - lo)
end

local root, rootChar, rootAt = nil, nil, 0
local function getPlayerPos(char)
    if not char then root = nil; return frameCamera end
    if char ~= rootChar or not root or elapsed >= rootAt then
        rootChar, rootAt = char, elapsed + 0.35
        root = char:FindFirstChild("HumanoidRootPart")
            or char:FindFirstChild("Torso") or char:FindFirstChild("UpperTorso")
    end
    if root then
        local pos = root.Position
        if typeof(pos) == "Vector3" then return pos end
        root = nil
    end
    return frameCamera
end

local function isHitVisible(hit)
    if not hit or not hit.Instance then return true end
    local inst = hit.Instance
    if inst:IsA("Terrain") then return true end
    if inst:IsA("BasePart") then
        return inst.Transparency < 1
    end
    return true
end

local function raycastVisible(origin, direction, params)
    local hit = Workspace:Raycast(origin, direction, params)
    if not hit or isHitVisible(hit) then return hit end
    local finish = origin + direction
    local step = direction.Unit * 0.05
    for i = 2, 16 do
        if (finish - hit.Position).Magnitude <= 0.06 then return nil end
        local start = hit.Position + step
        hit = Workspace:Raycast(start, finish - start, params)
        if not hit or isHitVisible(hit) then return hit end
    end
end

local function advance(p, movement, dt, horizon)
    local fall = -movement.Y
    if fall <= 0 then
        p.ProbeLeft = nil
        p.Position = p.Position + movement
        return
    end
    local sx, sz = movement.X / fall, movement.Z / fall
    if not p.ProbeLeft or p.ProbeLeft < fall or
       math.abs(sx - p.SlopeX) + math.abs(sz - p.SlopeZ) > 0.012 then
        local span = math.max(1, horizon * randf(0.8, 1) / dt)
        p.SlopeX, p.SlopeZ = sx, sz
        p.ProbeLeft = fall * span
        p.Impact = raycastVisible(p.Position, movement * span, groundParams)
    end
    local nextPos = p.Position + movement
    if p.Impact and nextPos.Y <= p.Impact.Position.Y then return p.Impact end
    p.ProbeLeft = p.ProbeLeft - fall
    p.Position = nextPos
end

local function getGround(x, z, baseY)
    return raycastVisible(
        Vector3.new(x, baseY + 500, z),
        Vector3.new(0, -2000, 0),
        groundParams
    )
end

local function isOccluded(target, camera)
    local origin = frameCamera
    local direction = target - origin
    local mag = direction.Magnitude
    if mag <= 0 then return false end

    local hit = raycastVisible(origin, direction, occlusionParams)
    if not hit then return false end
    return (hit.Position - origin).Magnitude < mag - 0.1
end

do
    -- The overlay can draw hundreds of times per second, while avatar pose
    -- changes come from the game. Sample part properties at 144 Hz, then
    -- reproject the cached boxes whenever the camera or local root moves.
    local parts, masks = {}, {}
    local partCount, maskCount = 0, 0
    local nextParts, nextPose = 0, 0
    local rootX, rootY, rootZ, headX, headY, headZ
    local sampleX, sampleY, sampleZ
    local cx, cy, cz, fx, fy, fz, rx, ry, rz, ux, uy, uz, halfW, halfH, scale
    local basisCamera, basisValid
    local unionLeft, unionTop, unionRight, unionBottom, unionNear
    local localTransparencySupported
    local min, max, abs, sqrt = math.min, math.max, math.abs, math.sqrt
    local huge = math.huge
    local corners, points, pointPool, hullScratch = {}, {}, {}, {}
    local pointCount = 0
    local cornerEdges = {1, 2, 4}

    local function pointLess(a, b)
        return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2])
    end
    local function cross(a, b, p)
        return (b[1]-a[1])*(p[2]-a[2])-(b[2]-a[2])*(p[1]-a[1])
    end
    local function addPoint(x, y, d)
        pointCount = pointCount + 1
        local p = pointPool[pointCount]
        if not p then p = {}; pointPool[pointCount] = p end
        local k = scale / d
        p[1], p[2] = halfW + x*k, halfH - y*k
        points[pointCount] = p
    end

    local function cameraBasis(camera, cf, look)
        local view = Config.frameViewport or camera.ViewportSize
        if not view or view.X <= 0 or view.Y <= 0 or not look then return false end
        local lx, ly, lz = look.X, look.Y, look.Z
        local arx, ary, arz, aux, auy, auz
        local ok, right, up = pcall(function() return cf.RightVector, cf.UpVector end)
        if ok and right and up then
            arx, ary, arz = right.X, right.Y, right.Z
            aux, auy, auz = up.X, up.Y, up.Z
        else
            local horizontal = sqrt(lx*lx + lz*lz)
            if horizontal < 0.001 then return false end
            arx, ary, arz = -lz/horizontal, 0, lx/horizontal
            aux, auy, auz = ary*lz-arz*ly, arz*lx-arx*lz, arx*ly-ary*lx
        end
        local degrees = Config.frameFov or camera.FieldOfView
        if type(degrees) ~= "number" or degrees <= 0 or degrees >= 175 then return false end
        local hw, hh = view.X*0.5, view.Y*0.5
        local k = hh / math.tan(math.rad(degrees)*0.5)
        local changed = not basisValid or basisCamera ~= camera or
            fx ~= lx or fy ~= ly or fz ~= lz or
            rx ~= arx or ry ~= ary or rz ~= arz or ux ~= aux or uy ~= auy or uz ~= auz or
            halfW ~= hw or halfH ~= hh or scale ~= k
        basisCamera, basisValid = camera, true
        fx, fy, fz, rx, ry, rz, ux, uy, uz = lx, ly, lz, arx, ary, arz, aux, auy, auz
        halfW, halfH, scale = hw, hh, k
        return true, changed
    end

    function Config.depthDelta(x, y, z)
        if basisValid then return x*fx + y*fy + z*fz end
    end

    function Config.depthAt(p)
        return Config.depthDelta(p.X-frameCamera.X, p.Y-frameCamera.Y, p.Z-frameCamera.Z)
    end

    local function scan(character)
        local ok, all = pcall(function() return character:GetDescendants() end)
        if not ok or type(all) ~= "table" then return end
        local n = 0
        for _, part in ipairs(all) do
            if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" then
                n = n + 1
                local e = parts[n]
                if not e then e = {pose={}, mask={edges={}}}; parts[n] = e end
                e.part = part
                if n >= 64 then break end
            end
        end
        for i=n+1,partCount do parts[i].part=nil; parts[i].visible=false end
        partCount = n
    end

    local function capture(e, x, y, z)
        local part = e.part
        if part.Transparency >= 0.98 then return false end
        if localTransparencySupported ~= false then
            local ok, modifier = pcall(function() return part.LocalTransparencyModifier end)
            localTransparencySupported = ok and type(modifier) == "number"
            if localTransparencySupported and modifier >= 0.98 then return false end
        end
        local pos, size = part.Position, part.Size
        if not pos or not size then return false end
        local ok, pivot = pcall(function() return part:GetPivot() end)
        local a, b, c
        if ok and pivot then
            local axes, right, up, look = pcall(function() return pivot.RightVector, pivot.UpVector, pivot.LookVector end)
            if axes then a, b, c = right, up, look end
        end
        local ax, ay, az = size.X*0.5, size.Y*0.5, size.Z*0.5
        local axx, axy, axz, bxx, bxy, bxz, cxx, cxy, cxz
        if a and b and c then
            axx, axy, axz = a.X*ax, a.Y*ax, a.Z*ax
            bxx, bxy, bxz = b.X*ay, b.Y*ay, b.Z*ay
            cxx, cxy, cxz = c.X*az, c.Y*az, c.Z*az
        else
            local radius = sqrt(ax*ax+ay*ay+az*az)
            axx, axy, axz, bxx, bxy, bxz, cxx, cxy, cxz = radius,0,0,0,radius,0,0,0,radius
        end
        local px, py, pz = pos.X-x, pos.Y-y, pos.Z-z
        if e.visible and e.px==px and e.py==py and e.pz==pz and
            e.axx==axx and e.axy==axy and e.axz==axz and e.bxx==bxx and e.bxy==bxy and e.bxz==bxz and
            e.cxx==cxx and e.cxy==cxy and e.cxz==cxz then return true, false end
        e.px,e.py,e.pz = px,py,pz
        e.axx,e.axy,e.axz,e.bxx,e.bxy,e.bxz,e.cxx,e.cxy,e.cxz = axx,axy,axz,bxx,bxy,bxz,cxx,cxy,cxz
        local pose = e.pose
        for i=0,7 do
            local aSign = i%2==0 and -1 or 1
            local bSign = math.floor(i/2)%2==0 and -1 or 1
            local cSign = i<4 and -1 or 1
            local k = i*3+1
            pose[k]   = px+aSign*axx+bSign*bxx+cSign*cxx
            pose[k+1] = py+aSign*axy+bSign*bxy+cSign*cxy
            pose[k+2] = pz+aSign*axz+bSign*bxz+cSign*cxz
        end
        return true, true
    end

    local function sample(character, x, y, z)
        local changed = false
        local ok, head = pcall(function() return character:FindFirstChild("Head") end)
        if ok and head then
            local good, pos = pcall(function() return head.Position end)
            if good and pos then headX,headY,headZ = pos.X-x,pos.Y-y,pos.Z-z
            else headX = nil end
        else headX = nil end
        for i=1,partCount do
            local e = parts[i]
            local prev = e.visible
            local ok, visible, moved = pcall(capture,e,x,y,z)
            e.visible = ok and visible
            if not not prev ~= not not e.visible or moved then changed = true end
        end
        return changed
    end

    local function projectBox(e,x,y,z)
        local pose = e.pose
        local near, far = huge, -huge
        pointCount = 0
        for i=1,24,3 do
            local dx,dy,dz = x+pose[i],y+pose[i+1],z+pose[i+2]
            local d = dx*fx+dy*fy+dz*fz
            near,far = min(near,d),max(far,d)
            local a,b = dx*rx+dy*ry+dz*rz, dx*ux+dy*uy+dz*uz
            corners[i],corners[i+1],corners[i+2] = a,b,d
            if d >= 0.06 then addPoint(a,b,d) end
        end
        if far <= 0.06 then return end

        -- Only boxes that actually straddle the near plane require edge clipping.
        if near < 0.06 then
            for i=0,7 do
                local n=i*3+1
                local d=corners[n+2]
                for _,step in ipairs(cornerEdges) do
                    if math.floor(i/step)%2==0 then
                        local j=(i+step)*3+1
                        local q=corners[j+2]
                        if (d>=0.06)~=(q>=0.06) then
                            local t=(0.06-d)/(q-d)
                            addPoint(corners[n]+(corners[j]-corners[n])*t,
                                corners[n+1]+(corners[j+1]-corners[n+1])*t,0.06)
                        end
                    end
                end
            end
        end
        if pointCount<3 then return end
        for i=#points,pointCount+1,-1 do points[i]=nil end

        local left,top,right,bottom=huge,huge,-huge,-huge
        for i=1,pointCount do
            local p=points[i]
            left,top,right,bottom=min(left,p[1]),min(top,p[2]),max(right,p[1]),max(bottom,p[2])
        end
        if right<0 or left>halfW*2 or bottom<0 or top>halfH*2 then return end
        table.sort(points,pointLess)
        local n=0
        for i=1,pointCount do
            local p=points[i]
            while n>=2 and cross(hullScratch[n-1],hullScratch[n],p)<=0 do n=n-1 end
            n=n+1;hullScratch[n]=p
        end
        local lower=n
        for i=pointCount-1,1,-1 do
            local p=points[i]
            while n>lower and cross(hullScratch[n-1],hullScratch[n],p)<=0 do n=n-1 end
            n=n+1;hullScratch[n]=p
        end
        n=n-1
        if n<3 then return end
        local m=e.mask
        local edges=m.edges
        local k=0
        for i=1,n do
            local p,q=hullScratch[i],hullScratch[i%n+1]
            local ex,ey=q[1]-p[1],q[2]-p[2]
            local len=sqrt(ex*ex+ey*ey)
            if len>0 then
                local nx,ny=-ey/len,ex/len
                edges[k+1],edges[k+2],edges[k+3]=nx,ny,-nx*p[1]-ny*p[2]
                k=k+3
            end
        end
        m.count=k
        m.left,m.top,m.right,m.bottom,m.near=left,top,right,bottom,max(0.06,near)
        m.pointX,m.pointY=hullScratch[1][1],hullScratch[1][2]
        return m
    end

    local function rebuild(x,y,z)
        maskCount=0
        unionLeft,unionTop,unionRight,unionBottom,unionNear=huge,huge,-huge,-huge,huge
        for i=1,partCount do
            local e=parts[i]
            if e.visible then
                local m=projectBox(e,x,y,z)
                if m then
                    maskCount=maskCount+1;masks[maskCount]=m
                    unionLeft,unionTop=min(unionLeft,m.left),min(unionTop,m.top)
                    unionRight,unionBottom=max(unionRight,m.right),max(unionBottom,m.bottom)
                    unionNear=min(unionNear,m.near)
                end
            end
        end
    end

    local function disjoint(left,top,right,bottom,m,pad)
        return right+pad<m.left or left-pad>m.right or bottom+pad<m.top or top-pad>m.bottom
    end

    local function outsideUnion(left,top,right,bottom,pad,depth)
        return maskCount==0 or depth<=unionNear+0.06 or
            right+pad<unionLeft or left-pad>unionRight or bottom+pad<unionTop or top-pad>unionBottom
    end

    local wasFirstPerson=false
    function Config.updateAvatarOcclusion(character,camera,cf,look)
        Config.drawDepth=nil
        local dirty=false
        if character~=lastCharacter then
            lastCharacter=character
            groundParams.FilterDescendantsInstances=character and {character} or {}
            occlusionParams.FilterDescendantsInstances=character and {character} or {}
            nextParts,nextPose=0,0
            sampleX=nil
            partCount,maskCount=0,0
            headX=nil
            wasFirstPerson=false
            dirty=true
        end
        local x,y,z=frameCenter.X,frameCenter.Y,frameCenter.Z
        local sampleDue=elapsed+0.000001>=nextPose
        if sampleX then
            local dx,dy,dz=x-sampleX,y-sampleY,z-sampleZ
            if dx*dx+dy*dy+dz*dz>0.45*0.45 then sampleDue=true end
        end
        if character and elapsed+0.000001>=nextParts then
            scan(character)
            nextParts=elapsed+0.35
            sampleDue=true
            dirty=true
        end
        if character and sampleDue then
            if sample(character,x,y,z) then dirty=true end
            sampleX,sampleY,sampleZ=x,y,z
            if nextPose>elapsed or nextPose==0 then nextPose=elapsed+1/144
            else nextPose=nextPose+max(1,math.floor((elapsed-nextPose)*144)+1)/144 end
        elseif not character and sampleDue then
            nextPose=elapsed+1/144
        end

        cf=cf or camera.CFrame
        look=look or cf.LookVector
        local camX,camY,camZ=frameCamera.X,frameCamera.Y,frameCamera.Z
        if sampleDue or not basisValid or camera~=basisCamera or not look or
            look.X~=fx or look.Y~=fy or look.Z~=fz then
            local ok, changed=cameraBasis(camera,cf,look)
            basisValid=ok
            if changed then dirty=true end
        end
        if rootX~=x or rootY~=y or rootZ~=z or cx~=camX or cy~=camY or cz~=camZ then dirty=true end
        rootX,rootY,rootZ,cx,cy,cz=x,y,z,camX,camY,camZ
        local firstPerson=false
        if headX then
            local dx,dy,dz=x+headX-cx,y+headY-cy,z+headZ-cz
            firstPerson=dx*dx+dy*dy+dz*dz<0.75*0.75
        end
        if firstPerson~=wasFirstPerson then dirty=true end
        wasFirstPerson=firstPerson
        if firstPerson or not character or not basisValid then
            maskCount=0
        elseif dirty then
            rebuild(x-cx,y-cy,z-cz)
        end
    end

    local function interval(m,x1,y1,x2,y2,pad)
        local lo,hi=0,1
        local dx,dy=x2-x1,y2-y1
        local e=m.edges
        for i=1,m.count,3 do
            local origin=e[i]*x1+e[i+1]*y1+e[i+2]+pad
            local direction=e[i]*dx+e[i+1]*dy
            if abs(direction)<0.000001 then
                if origin<0 then return end
            elseif direction>0 then lo=max(lo,-origin/direction)
            else hi=min(hi,-origin/direction) end
            if lo>hi then return end
        end
        return lo,hi
    end

    function Config.maskLine(a,b,width,d1,d2)
        d1=d1 or Config.drawDepth
        d2=d2 or d1
        if maskCount==0 or not d1 or d1<=0 or d2<=0 then return false end
        local x1,y1,x2,y2=a.X,a.Y,b.X,b.Y
        -- A small shared padding covers the silhouette between pose samples.
        local pad=max(1,width*0.5+1.5)
        local left,top,right,bottom=min(x1,x2),min(y1,y2),max(x1,x2),max(y1,y2)
        local depth=max(d1,d2)
        if outsideUnion(left,top,right,bottom,pad,depth) then return false end
        local inv1,inv2=1/d1,1/d2
        for i=1,maskCount do
            local m=masks[i]
            if depth>m.near+0.06 and not disjoint(left,top,right,bottom,m,pad) then
                local lo,hi=interval(m,x1,y1,x2,y2,pad)
                if lo then
                    local nearInv=min((1-lo)*inv1+lo*inv2,(1-hi)*inv1+hi*inv2)
                    if nearInv>0 and 1/nearInv>m.near+0.06 then return true end
                end
            end
        end
        return false
    end

    function Config.maskCircle(p,radius)
        local d=Config.drawDepth
        if maskCount==0 or not d or d<=0 then return false end
        local x,y=p.X,p.Y
        local pad=radius+1.5
        if outsideUnion(x,y,x,y,pad,d) then return false end
        for i=1,maskCount do
            local m=masks[i]
            if d>m.near+0.06 and not disjoint(x,y,x,y,m,pad) then
                local inside=true
                local e=m.edges
                for j=1,m.count,3 do
                    if e[j]*x+e[j+1]*y+e[j+2]+pad<0 then inside=false;break end
                end
                if inside then return true end
            end
        end
        return false
    end

    function Config.maskTriangle(a,b,c)
        local d=Config.drawDepth
        if maskCount==0 or not d or d<=0 then return false end
        local ax,ay,bx,by,tx,ty=a.X,a.Y,b.X,b.Y,c.X,c.Y
        local left,top,right,bottom=min(ax,bx,tx),min(ay,by,ty),max(ax,bx,tx),max(ay,by,ty)
        local pad=1.5
        if outsideUnion(left,top,right,bottom,pad,d) then return false end
        for i=1,maskCount do
            local m=masks[i]
            if d>m.near+0.06 and not disjoint(left,top,right,bottom,m,pad) then
                if interval(m,ax,ay,bx,by,pad) or interval(m,bx,by,tx,ty,pad) or interval(m,tx,ty,ax,ay,pad) then return true end
                local x,y=m.pointX,m.pointY
                local u=(bx-ax)*(y-ay)-(by-ay)*(x-ax)
                local v=(tx-bx)*(y-by)-(ty-by)*(x-bx)
                local w=(ax-tx)*(y-ty)-(ay-ty)*(x-tx)
                if (u>=0 and v>=0 and w>=0) or (u<=0 and v<=0 and w<=0) then return true end
            end
        end
        return false
    end
end

local COL_SNOW_ARM = Color3.fromRGB(200, 220, 255)
local COL_SNOW_CORE = Color3.fromRGB(255, 255, 255)
local COL_SNOW_LAND = Color3.fromRGB(210, 228, 255)
local COL_RAIN = Color3.fromRGB(161, 199, 232)
local COL_SPLASH = Color3.fromRGB(199, 227, 255)
local COL_BOLT_CORE = Color3.fromRGB(255, 255, 255)
local COL_FIREFLY_CORE = Color3.fromRGB(255, 255, 200)

local function stroke(a, b, color, width, alpha, d1, d2)
    if Config.maskLine(a, b, width, d1, d2) then return end
    local l = getLine()
    local st = lineStyle[activeLines]
    local ax, ay, bx, by = a.X, a.Y, b.X, b.Y
    if st.ax ~= ax or st.ay ~= ay then
        l.From, st.ax, st.ay = a, ax, ay
    end
    if st.bx ~= bx or st.by ~= by then
        l.To, st.bx, st.by = b, bx, by
    end
    if st.width ~= width then l.Thickness = width; st.width = width end
    paint(l, st, color, alpha)
end

local function dot(pos, r, color, alpha)
    if Config.maskCircle(pos, r) then return end
    local c = getCircle()
    local st = circleStyle[activeCircles]
    local radius = math.max(0.7, math.floor(r * 16 + 0.5) / 16)
    local x, y = pos.X, pos.Y
    if st.x ~= x or st.y ~= y then
        c.Position, st.x, st.y = pos, x, y
    end
    if st.radius ~= radius then c.Radius = radius; st.radius = radius end
    paint(c, st, color, alpha)
end

local rose = Color3.fromRGB(255, 141, 184)
local blush = Color3.fromRGB(255, 214, 228)
local pollen = Color3.fromRGB(255, 218, 130)
local function blossom(sc, r, spin, alpha)
    -- Small blossoms use five colored dots to preserve their silhouette.
    if r < 5 or quality == "Low" then
        for i = 0, 4 do
            local a = spin + i * math.pi * 0.4
            dot(Vector2.new(sc.X + math.cos(a) * r * 0.58, sc.Y + math.sin(a) * r * 0.58), r * 0.36, i % 2 == 0 and rose or blush, alpha)
        end
        dot(sc, r * 0.2, pollen, alpha)
        return
    end
    for i = 0, 4 do
        local a = spin + i * math.pi * 0.4
        local x, y = math.cos(a) * r, math.sin(a) * r
        local cx, cy = sc.X, sc.Y
        local root = Vector2.new(cx + x * 0.12, cy + y * 0.12)
        local left = Vector2.new(cx + x * 0.65 - y * 0.32, cy + y * 0.65 + x * 0.32)
        local right = Vector2.new(cx + x * 0.65 + y * 0.32, cy + y * 0.65 - x * 0.32)
        local capL = Vector2.new(cx + x * 0.94 - y * 0.15, cy + y * 0.94 + x * 0.15)
        local capR = Vector2.new(cx + x * 0.94 + y * 0.15, cy + y * 0.94 - x * 0.15)
        local notch = Vector2.new(cx + x * 0.91, cy + y * 0.91)
        if not Config.maskTriangle(root, left, capL) then
            local t = getTri()
            t.PointA, t.PointB, t.PointC = root, left, capL
            paint(t, triStyle[activeTris], rose, alpha)
        end
        if not Config.maskTriangle(root, capL, notch) then
            local t = getTri()
            t.PointA, t.PointB, t.PointC = root, capL, notch
            paint(t, triStyle[activeTris], rose, alpha)
        end
        if not Config.maskTriangle(root, notch, capR) then
            local t = getTri()
            t.PointA, t.PointB, t.PointC = root, notch, capR
            paint(t, triStyle[activeTris], blush, alpha)
        end
        if not Config.maskTriangle(root, capR, right) then
            local t = getTri()
            t.PointA, t.PointB, t.PointC = root, capR, right
            paint(t, triStyle[activeTris], blush, alpha)
        end
    end
    dot(sc, math.max(1, r * 0.18), pollen, alpha)
end

local function settleMark(sc, r, age, flower)
    local a = math.max(0, math.min(1, age))
    if flower then
        blossom(sc, math.max(2, r * 1.7), a * 0.15, 0.95 * (1 - a))
        return
    end
    local w = math.max(2.4, r * (1.2 + a * 0.6))
    local h = math.max(0.85, w * 0.26)
    local tint = COL_SNOW_LAND
    for i = 0, 5 do
        local t = i * math.pi / 3
        local u = (i + 1) * math.pi / 3
        stroke(Vector2.new(sc.X + math.cos(t) * w, sc.Y + math.sin(t) * h),
            Vector2.new(sc.X + math.cos(u) * w, sc.Y + math.sin(u) * h), tint, 1, 0.72 * (1 - a))
    end
    dot(sc, math.max(1, r * 0.45), COL_SNOW_CORE, 0.85 * (1 - a))
end

local function drawSnowflakeShape(cx, cy, r, angle, alpha)

    for i = 0, 2 do
        local a = angle + i * PI3
        local ca, sa = math.cos(a), math.sin(a)
        stroke(Vector2.new(cx - ca * r, cy - sa * r), Vector2.new(cx + ca * r, cy + sa * r), COL_SNOW_ARM, 1, alpha * 0.86)
    end

    if r > 6 and quality == "High" then
        local bl = r * 0.42
        for i = 0, 5 do
            local a = angle + i * PI3
            local ca, sa = math.cos(a), math.sin(a)
            local bx = cx + ca * r * 0.55
            local by = cy + sa * r * 0.55

            for b = -1, 1, 2 do
                local ba = a + b * PI3
                stroke(Vector2.new(bx, by), Vector2.new(bx + math.cos(ba) * bl, by + math.sin(ba) * bl), COL_SNOW_ARM, 1, alpha * 0.86)
            end
        end
    end

    dot(Vector2.new(cx, cy), math.max(1, r * 0.22), COL_SNOW_CORE, alpha)
end

local function snowy()
    return Config.Mode == "Snow" or Config.Mode == "Blizzard" or Config.Mode == "Blossoms"
end

local function tune()
    local mode = Config.Mode
    local fine, storm, petals = mode == "Drizzle", mode == "Blizzard", mode == "Blossoms"
    local factor = density * (quality == "Low" and 0.65 or 0.94)
    Config.RAIN_COUNT = math.floor(factor * (fine and 44 or 60))
    Config.RAIN_RADIUS = fine and 34 or 48
    Config.RAIN_LENGTH = fine and 1.45 or 3.1
    Config.RAIN_SPEED_MIN = fine and 25 or 45
    Config.RAIN_SPEED_MAX = fine and 39 or 75
    Config.RAIN_HEIGHT_MIN = fine and 10 or 16
    Config.RAIN_HEIGHT_MAX = fine and 32 or 58
    Config.SPLASH_SIZE = fine and 0.36 or 0.68
    Config.SPLASH_DURATION = fine and 0.23 or 0.34
    Config.SPLASH_SEGMENTS = quality == "High" and 16 or 10
    Config.SNOW_COUNT = math.floor(factor * (petals and 76 or storm and 185 or 130))
    Config.SNOW_RADIUS = petals and 34 or storm and 54 or 55
    Config.SNOW_SPEED = petals and 5 or storm and 24 or 12
    Config.SNOW_HEIGHT_MIN = petals and 7 or 14
    Config.SNOW_HEIGHT_MAX = petals and 21 or 38
    Config.SNOW_DRIFT = petals and 1.6 or storm and 3 or 0.85
    Config.FIREFLY_COUNT = math.max(20, math.floor(36 * factor))
end
tune()

local function updateGust(dt)
    if not Config.GUST_ENABLED then
        gustActive = false
        gustTimer = 0
        gustElapsed = 0
        gustIntensity = 0
        return
    end

    if gustActive then
        gustElapsed = gustElapsed + dt
        gustTimer = gustTimer - dt
        if gustTimer <= 0 then
            gustActive = false
            gustIntensity = 0
            gustElapsed = 0
            gustNextTimer = randf(Config.GUST_MIN_INTERVAL, Config.GUST_MAX_INTERVAL)
        else

            local fade = Config.GUST_FADE_DURATION
            if fade < 0.01 then fade = 0.01 end
            local fadeInFrac = math.min(1.0, gustElapsed / fade)
            local fadeOutFrac = math.min(1.0, gustTimer / fade)
            gustIntensity = math.min(fadeInFrac, fadeOutFrac)
        end
    else
        gustNextTimer = gustNextTimer - dt
        if gustNextTimer <= 0 then

            gustActive = true
            gustTimer = randf(Config.GUST_MIN_DURATION, Config.GUST_MAX_DURATION)
            gustElapsed = 0
            gustDirX = randf(-Config.GUST_DIRECTION_X, Config.GUST_DIRECTION_X)
            gustDirZ = randf(-Config.GUST_DIRECTION_Z, Config.GUST_DIRECTION_Z)
            gustSpeedMul = randf(1.0, Config.GUST_SPEED_MULT)
            gustCountMul = randf(1.0, Config.GUST_COUNT_MULT)
        end
    end
end

local forwardX, forwardZ, viewX, viewY, viewZ

local tanX, tanY, fovCamera
local function readFov(camera) return camera.FieldOfView end
local function updateBounds(camera)
    local degrees, view = Config.frameFov, Config.frameViewport
    if not view or view.X <= 0 or view.Y <= 0 or type(degrees) ~= "number" or degrees <= 0 or degrees >= 175 then
        tanX, tanY = nil, nil
        return
    end
    if tanX and camera == fovCamera and Config.boundsFov == degrees and Config.boundsW == view.X and Config.boundsH == view.Y then
        return
    end
    fovCamera = camera
    Config.boundsFov, Config.boundsW, Config.boundsH = degrees, view.X, view.Y
    tanY = math.tan(math.rad(degrees) * 0.5) * 1.09
    tanX = tanY * view.X / view.Y
end
local fast, px, py, pz, hx, hy, focus, upX, upY, upZ
local function prepareProjection(cam)
    fast = false
    if not tanX or not forwardX then return end
    local view = Config.frameViewport
    if not view or view.Y <= 0 or view.X <= 0 then return end
    px, py, pz = frameCamera.X, frameCamera.Y, frameCamera.Z
    hx, hy = view.X * 0.5, view.Y * 0.5
    focus = hy * 1.09 / tanY
    upX, upY, upZ = -forwardX * viewY, forwardX * viewX + forwardZ * viewZ, -forwardZ * viewY
    local offset = hy * 0.55
    local probe = frameCamera + Vector3.new(viewX - forwardZ * offset / focus, viewY, viewZ + forwardX * offset / focus) * 24
    local sc, ok = WorldToScreen(probe)
    fast = ok and sc and math.abs(sc.X - hx - offset) < 0.8 and math.abs(sc.Y - hy) < 0.8
end

local function screenXYZ(x, y, z)
    local depth = x * viewX + y * viewY + z * viewZ
    if depth <= 0.05 then return nil, false end
    local k = focus / depth
    local u = (z * forwardX - x * forwardZ) * k
    local v = (x * upX + y * upY + z * upZ) * k
    if math.abs(u) > hx or math.abs(v) > hy then return nil, false end
    return Vector2.new(hx + u, hy - v), true
end

function Config.projectVisible(p)
    local sc, ok = WorldToScreen(p)
    return sc, ok
end

local function project(p)
    if not fast then return Config.projectVisible(p) end
    return screenXYZ(p.X - px, p.Y - py, p.Z - pz)
end

local function inFront(dx, dy, dz)
    if not viewX then return true end
    local depth = dx * viewX + dy * viewY + dz * viewZ
    if depth <= 0 then return false end
    if not forwardX then return true end
    if not fast or not tanX then return math.abs(dx * forwardZ - dz * forwardX) < depth * 5 end
    if math.abs(dx * forwardZ - dz * forwardX) > depth * tanX then return false end
    local along = dx * forwardX + dz * forwardZ
    return math.abs(dy * (viewX * forwardX + viewZ * forwardZ) - along * viewY) <= depth * tanY
end
-- The player owns the weather field. Camera distance only affects projection and detail.
function Config.range2(x, z)
    local dx, dz = x - frameCenter.X, z - frameCenter.Z
    return dx * dx + dz * dz
end
local function scatter(p, radius)
    local center = frameCenter
    local r = math.min(radius, math.max(8, Config.MAX_RENDER_DISTANCE * 0.8))
    local width = 2 * r
    if not p.homeX or p.span ~= r then
        p.span = r
        p.homeX = center.X + width * ((p.slot * 0.754877666) % 1 - 0.5)
        p.homeZ = center.Z + width * ((p.slot * 0.569840291) % 1 - 0.5)
    end
    local dx = (p.homeX - center.X + r) % width - r
    local dz = (p.homeZ - center.Z + r) % width - r
    p.homeX, p.homeZ = center.X + dx, center.Z + dz
    p.originY = center.Y
    local jitter = r * 0.105
    return p.homeX + randf(-jitter, jitter), p.homeZ + randf(-jitter, jitter)
end

local recycleBudget = 0
local function outside(p, radius)
    if not frameCenter then return false end
    local r = math.min(radius, math.max(8, Config.MAX_RENDER_DISTANCE * 0.8))
    return p.span ~= r or math.abs(p.homeX - frameCenter.X) > r
        or math.abs(p.homeZ - frameCenter.Z) > r
        or math.abs(p.originY - frameCenter.Y) > 65
end

local function createFlake(i) return { slot = i } end

local function spawnFlake(f, seed)
    local center = frameCenter
    if not center then return end
    local x, z = scatter(f, Config.SNOW_RADIUS)
    if Config.Mode == "Blizzard" then x = x - 12 end

    local ground = getGround(x, z, center.Y)
    local groundY = ground and ground.Position.Y or center.Y

    local h = randf(Config.SNOW_HEIGHT_MIN, Config.SNOW_HEIGHT_MAX)
    if seed then h = 1 + h * ((f.slot * 0.618034) % 1) end
    f.Position = Vector3.new(x, groundY + h, z)
    f.floorLimit = groundY - 8

    f.SpeedMul = randf(0.7, 1.3)
    f.DriftX = randf(-Config.SNOW_DRIFT, Config.SNOW_DRIFT)
    f.DriftZ = randf(-Config.SNOW_DRIFT, Config.SNOW_DRIFT)
    f.Spin = randf(0, math.pi * 2)
    f.SpinVel = randf(0.8, 2.8) * (math.random() > 0.5 and 1 or -1)
    f.Size = randf(0.14, 0.40)
    f.Landed = false
    f.LandTimer = 0
    f.LandDuration = 0
    f.CachedOccluded = false
    f.CheckAt = nil
    f.ProbeLeft, f.Impact = nil, nil
end

local function projectParticle(f)
    if f.CachedOccluded and f.CheckAt and elapsed < f.CheckAt then return nil, false end
    return project(f.Position)
end

local function canSee(f, pos, camera)
    if not f.CheckAt or elapsed >= f.CheckAt then
        f.CheckAt = elapsed + SNOW_OCCLUSION_INTERVAL
        f.CachedOccluded = isOccluded(pos, camera)
    end
    return not f.CachedOccluded
end

local function tickSnow(dt, camPos, camera)
    local maxRenderSqr = Config.MAX_RENDER_DISTANCE * Config.MAX_RENDER_DISTANCE
    local fadeLimit = math.max(Config.SNOW_RADIUS * 1.45, Config.MAX_RENDER_DISTANCE * 0.72) ^ 2

    local gi = gustIntensity
    local snowSpeedMul = 1.0 + (gustSpeedMul - 1.0) * gi
    local gustDriftX = 0
    local gustDriftZ = 0
    if gi > 0 then
        local gustStrength = (gustSpeedMul - 1.0) * 8 * gi
        gustDriftX = math.tan(math.rad(gustDirX)) * gustStrength
        gustDriftZ = math.tan(math.rad(gustDirZ)) * gustStrength
    end

    for _, f in ipairs(s_flakes) do
        if not f.Position or outside(f, Config.SNOW_RADIUS) then
            if recycleBudget > 0 then
                recycleBudget = recycleBudget - 1
                spawnFlake(f, true)
            end
        else

            if not f.Landed then
                local fallSpeed = Config.SNOW_SPEED * f.SpeedMul * snowSpeedMul
                local wind = Config.Mode == "Blizzard" and 14 or Config.Mode == "Blossoms" and 2 or 0
                local movement = Vector3.new(
                    (wind + f.DriftX + gustDriftX) * dt,
                    -fallSpeed * dt,
                    (f.DriftZ + gustDriftZ) * dt
                )
                local hit = advance(f, movement, dt, 0.48)
                if hit then
                    f.Position = hit.Position + hit.Normal * 0.035
                    f.CheckAt = nil
                    f.Landed = true
                    f.LandDuration = landings and randf(0.42, 0.82) or 0
                    f.LandTimer = f.LandDuration
                else
                    f.Spin = f.Spin + f.SpinVel * dt
                    if f.Position.Y <= f.floorLimit then spawnFlake(f) end
                end
            else

                f.LandTimer = f.LandTimer - dt
                if f.LandTimer <= 0 then
                    spawnFlake(f)
                end
            end

            local dx = f.Position.X - camPos.X
            local dy = f.Position.Y - camPos.Y
            local dz = f.Position.Z - camPos.Z
            local distSqr = dx * dx + dy * dy + dz * dz

            local radial2 = Config.range2(f.Position.X, f.Position.Z)
            if radial2 <= maxRenderSqr and radial2 < fadeLimit and inFront(dx, dy, dz) then
                local sc, onScreen = projectParticle(f)
                if onScreen then
                    if canSee(f, f.Position, camera) then
                        Config.drawDepth = Config.depthAt(f.Position)
                        local dist = math.sqrt(distSqr)
                        local screen_r = size * math.clamp(f.Size * 185 / (dist + 4), 1.9, 6)
                        local alpha = math.min(1, (1 - radial2 / fadeLimit) * 1.45)
                        if alpha > 1.0 then alpha = 1.0 end

                        local petals = Config.Mode == "Blossoms"
                        if f.Landed then
                            local life = f.LandTimer / math.max(f.LandDuration, 0.001)
                            local settle = 1 - life
                            alpha = alpha * life * life
                            screen_r = screen_r * (0.6 + 0.4 * life)
                            if alpha > 0.025 then
                                settleMark(sc, screen_r, settle, petals)
                            end
                        elseif alpha >= 0.02 then
                            if petals then
                                blossom(sc, math.clamp(screen_r * 2.5, 1.5, 10), f.Spin, alpha)
                            elseif screen_r > 4.2 and quality ~= "Low" then
                                drawSnowflakeShape(sc.X, sc.Y, math.min(8, screen_r), f.Spin, alpha)
                            else
                                dot(sc, screen_r, COL_SNOW_CORE, alpha * 0.89)
                            end
                        end
                    end
                end
            end
        end
    end
end

local rainDir
local function spawnPosition(drop, seed)
    local center = frameCenter
    if not center then return end

    local dyAbs = math.max(0.01, math.abs(rainDir.Y))

    local targetX, targetZ = scatter(drop, Config.RAIN_RADIUS)

    local spawnH = randf(Config.RAIN_HEIGHT_MIN, Config.RAIN_HEIGHT_MAX)

    if seed then spawnH = 1 + spawnH * ((drop.slot * 0.618034) % 1) end
    local offsetDist = spawnH / dyAbs
    local spawnX = targetX - rainDir.X * offsetDist
    local spawnZ = targetZ - rainDir.Z * offsetDist

    local ground = getGround(spawnX, spawnZ, center.Y)
    local groundY = ground and ground.Position.Y or center.Y

    drop.floorLimit = groundY - 8
    return Vector3.new(spawnX, groundY + spawnH, spawnZ)
end

local function createDrop(i)
    local line = table.remove(Config.spareRain) or Drawing.new("Line")
    line.Color = paletteMap[COL_RAIN] or COL_RAIN
    local strength = randf(0.77, 1)
    line.Transparency = opacity(strength)
    line.Thickness = 1
    line.Visible = false

    local drop = { slot = i,

        Line = line,
        Strength = strength,

        SpeedMul = randf(Config.RAIN_SPEED_MIN, Config.RAIN_SPEED_MAX) / Config.RAIN_BASE_SPEED,
        SplashAge = -1,
        SplashPosition = nil,
        SplashNormal = nil,
        CachedOccluded = false,

        Showing = false,
    }
    drop.Position = spawnPosition(drop, true)
    return drop
end

local function respawn(drop, seed)
    drop.ProbeLeft, drop.Impact, drop.CheckAt = nil, nil, nil
    drop.Position = spawnPosition(drop, seed)

    drop.SpeedMul = randf(Config.RAIN_SPEED_MIN, Config.RAIN_SPEED_MAX) / Config.RAIN_BASE_SPEED
end

local function startSplash(drop, hit)
    if not landings then return end
    if hit.Normal.Y < 0.5 then return end

    drop.SplashPosition = hit.Position + hit.Normal * 0.02
    drop.SplashNormal = hit.Normal
    drop.SplashAge = 0
    drop.SplashCheck = 0
    drop.SplashEye = nil
    drop.Right = nil
end

local splashBudget = 0
local points, rings = {}, {}
Config.ringDepths = {}
local function updateSplash(drop, dt, camera)
    if drop.SplashAge < 0 then return end

    drop.SplashAge = drop.SplashAge + dt
    local alpha = drop.SplashAge / Config.SPLASH_DURATION

    if alpha >= 1 then
        drop.SplashAge = -1
        return
    end

    if not landings or splashBudget <= 0 then return end
    local center = drop.SplashPosition
    local diff = center - frameCamera
    if not inFront(diff.X, diff.Y, diff.Z) then return end
    local dist = diff.Magnitude
    local reach = Config.MAX_RENDER_DISTANCE
    local radial = math.sqrt(Config.range2(center.X, center.Z))
    if radial >= reach then return end
    local fade = (1 - alpha) ^ 1.35 * math.min(1, (reach - radial) / math.max(12, reach * 0.22))
    if fade < 0.04 then return end
    if drop.SplashHidden and elapsed < drop.SplashCheck then return end
    local centerScreen, centerVisible = project(center)
    if not centerVisible then return end
    if elapsed >= drop.SplashCheck then
        drop.SplashHidden = isOccluded(center, camera)
        drop.SplashCheck = elapsed + 0.09
    end
    if drop.SplashHidden then return end
    Config.drawDepth = Config.depthAt(center)
    splashBudget = splashBudget - 1
    local radius = Config.SPLASH_SIZE * size * (1 - (1 - alpha) ^ 2) * 2.1
    local pixels = radius * (fast and focus or 600) / math.max(0.1, dist)
    if quality == "Low" then
        dot(centerScreen, size * (1.65 - alpha * 0.5), COL_SPLASH, fade * 0.85)
        return
    end
    if not drop.Right then
        local normal = drop.SplashNormal
        drop.Right = normal:Cross(Vector3.new(1, 0, 0)).Unit
        drop.Forward = normal:Cross(drop.Right).Unit
        drop.Phase = randf(0, 6.283)
    end
    local visibleRadius = math.max(radius, dist * 4.2 / (fast and focus or 600))
    local right, forward = drop.Right * visibleRadius, drop.Forward * visibleRadius
    if dist < 100 and alpha < 0.58 and Config.Mode ~= "Drizzle" then
        local u = alpha / 0.58
        local lateral = right * math.cos(drop.Phase) + forward * math.sin(drop.Phase)
        for side = -1, 1, 2 do
            local pos = center + lateral * side + drop.SplashNormal * ((1 + side * 0.24) * u * (1 - u))
            local p, ok = project(pos)
            if ok then
                Config.drawDepth = Config.depthAt(pos)
                dot(p, 1.3, COL_SNOW_CORE, (1 - u) * 0.8)
            end
            Config.drawDepth = Config.depthAt(center)
        end
    end
    local segments = math.min(Config.SPLASH_SEGMENTS, pixels < 7 and 6 or pixels < 15 and 10 or 16)
    local ring = rings[segments]
    if not ring then
        ring = { {}, {} }
        rings[segments] = ring
        for i = 1, segments do
            local angle = i * math.pi * 2 / segments
            ring[1][i], ring[2][i] = math.cos(angle), math.sin(angle)
        end
    end
    local cosRing, sinRing = ring[1], ring[2]

    local a, av = project(center + right)
    local b, bv = project(center + forward)
    if dist > 8 and av and bv then
        local x, y = centerScreen.X, centerScreen.Y
        local rx, ry = a.X - x, a.Y - y
        local fx, fy = b.X - x, b.Y - y
        local major = math.max(rx * rx + ry * ry, fx * fx + fy * fy)
        if major > 0 and math.abs(rx * fy - ry * fx) ^ 2 < major * 0.64 then
            if fx * fx + fy * fy > rx * rx + ry * ry then rx, ry, fx, fy = fx, fy, rx, ry end
            local k = math.sqrt((rx * rx + ry * ry + fx * fx + fy * fy) / major)
            stroke(Vector2.new(x - rx * k, y - ry * k), Vector2.new(x + rx * k, y + ry * k), COL_SPLASH, 1, fade * 0.68)
            return
        end
        for i = 1, segments do
            local c, s = cosRing[i], sinRing[i]
            points[i] = Vector2.new(x + rx * c + fx * s, y + ry * c + fy * s)
            Config.ringDepths[i] = Config.depthAt(center + right * c + forward * s)
        end
    else
        for i = 1, segments do
            local pos = center + right * cosRing[i] + forward * sinRing[i]
            local sp, v = project(pos)
            points[i] = v and sp or nil
            Config.ringDepths[i] = Config.depthAt(pos)
        end
    end

    for i = 1, segments do
        local a, b = points[i], points[i % segments + 1]
        if a and b then stroke(a, b, COL_SPLASH, 1, fade * 0.95, Config.ringDepths[i], Config.ringDepths[i % segments + 1]) end
    end
end

local ensureDropsCount
local function tickRain(dt, camPos, camera, target)
    splashBudget = quality == "High" and 18 or 10

    local gi = gustIntensity
    local angleX = Config.RAIN_ANGLE_X + gustDirX * gi
    local angleZ = Config.RAIN_ANGLE_Z + gustDirZ * gi
    local speedMul = (Config.Mode == "Thunder") and Config.THUNDER_SPEED_MULT or 1.0
    speedMul = speedMul * (1.0 + (gustSpeedMul - 1.0) * gi)

    rainDir = Vector3.new(
        math.tan(math.rad(angleX)),
        -1,
        math.tan(math.rad(angleZ))
    ).Unit
    ensureDropsCount(target)
    local rainOffset = rainDir * (Config.RAIN_LENGTH * size)
    local travel = Config.RAIN_BASE_SPEED * speedMul * dt
    local slopeX, slopeZ = rainDir.X / -rainDir.Y, rainDir.Z / -rainDir.Y
    local minimum = (Config.Mode == "Drizzle" and 3.2 or 6.5) * size
    local minSquared = minimum * minimum
    local maxRenderSqr = Config.MAX_RENDER_DISTANCE * Config.MAX_RENDER_DISTANCE

    for _, drop in ipairs(drops) do
        local show = false
        if not drop.Position or outside(drop, Config.RAIN_RADIUS) then
            if frameCenter and recycleBudget > 0 then
                recycleBudget = recycleBudget - 1
                respawn(drop, true)
            end
        else
            -- Reuse the predicted impact until wind changes the trajectory.
            local distance = travel * drop.SpeedMul
            if not drop.ProbeLeft or math.abs(slopeX - drop.SlopeX) + math.abs(slopeZ - drop.SlopeZ) > 0.012 then
                drop.SlopeX, drop.SlopeZ = slopeX, slopeZ
                drop.ProbeLeft = true
                local span = math.max(distance, (drop.Position.Y - drop.floorLimit) / -rainDir.Y)
                drop.Impact = raycastVisible(drop.Position, rainDir * span, groundParams)
            end
            local p = drop.Position
            local y = p.Y + rainDir.Y * distance
            local hit = drop.Impact and y <= drop.Impact.Position.Y and drop.Impact
            if not hit then
                drop.Position = Vector3.new(p.X + rainDir.X * distance, y, p.Z + rainDir.Z * distance)
            end
            if hit or drop.Position.Y <= drop.floorLimit then
                if hit then startSplash(drop, hit) end
                respawn(drop)
            else
                local top = drop.Position
                local dx, dy, dz = top.X - camPos.X, top.Y - camPos.Y, top.Z - camPos.Z
                if inFront(dx, dy, dz) and Config.range2(top.X, top.Z) <= maxRenderSqr and
                   not (drop.CachedOccluded and drop.CheckAt and elapsed < drop.CheckAt) then
                    local a, visible = project(top)
                    if visible then
                        local bottom = top + rainOffset
                        if drop.Impact and bottom.Y < drop.Impact.Position.Y then bottom = drop.Impact.Position end
                        local b, inView = project(bottom)
                        if inView then
                            local sx, sy = b.X - a.X, b.Y - a.Y
                            local len2 = sx * sx + sy * sy
                            if len2 < minSquared then
                                local length = math.sqrt(len2)
                                if length > 0.15 then
                                    local k = minimum / length
                                    b = Vector2.new(a.X + sx * k, a.Y + sy * k)
                                else
                                    b = Vector2.new(a.X + minimum * 0.16, a.Y + minimum)
                                end
                            end
                            if not drop.CheckAt or elapsed >= drop.CheckAt then
                                drop.CheckAt = elapsed + OCCLUSION_INTERVAL
                                drop.CachedOccluded = isOccluded((top + bottom) * 0.5, camera)
                            end
                            local width = math.max(1, math.floor(size * (Config.Mode == "Drizzle" and 1.1 or 1.6) + 0.5))
                            if not drop.CachedOccluded and not Config.maskLine(a, b, width, Config.depthAt(top), Config.depthAt(bottom)) then
                                if drop.LastSize ~= size then
                                    drop.Line.Thickness = width
                                    drop.LastSize = size
                                end
                                if drop.LastVisibility ~= visibility or drop.LastFade ~= Config.weatherPaintAlpha then
                                    drop.Line.Transparency = opacity(drop.Strength)
                                    drop.LastVisibility, drop.LastFade = visibility, Config.weatherPaintAlpha
                                end
                                drop.Line.From, drop.Line.To = a, b
                                show = true
                            end
                        end
                    end
                end
            end
        end
        if show ~= drop.Showing then
            drop.Line.Visible = show
            drop.Showing = show
        end
        if drop.SplashAge >= 0 then updateSplash(drop, dt, camera) end
    end
end

local corona = Color3.fromRGB(106, 143, 255)
local filament = Color3.fromRGB(187, 215, 255)
local function channel(a, b, depth, bend, offset)
    local path = { a, offset = offset, blocked = {}, refresh = 0 }
    local function split(p, q, n, r)
        if n == 0 then path[#path + 1] = q return end
        local m = (p + q) * 0.5 + Vector3.new(randf(-r, r), 0, randf(-r, r))
        split(p, m, n - 1, r * 0.55)
        split(m, q, n - 1, r * 0.55)
    end
    split(a, b, depth, bend)
    return path
end

local function spawnBolt(playerPos)
    local angle = randf(0, math.pi * 2)
    local dx, dz = math.cos(angle), math.sin(angle)
    local look = Workspace.CurrentCamera.CFrame.LookVector
    if look then
        local len = math.sqrt(look.X ^ 2 + look.Z ^ 2)
        if len > 0.1 then
            local yaw = randf(-0.56, 0.56)
            dx = (look.X * math.cos(yaw) - look.Z * math.sin(yaw)) / len
            dz = (look.Z * math.cos(yaw) + look.X * math.sin(yaw)) / len
        end
    end
    local radius = math.min(Config.THUNDER_BOLT_RADIUS, Config.MAX_RENDER_DISTANCE * 0.95)
    local distance = randf(math.min(80, radius * 0.62), radius)
    local x, z = playerPos.X + dx * distance, playerPos.Z + dz * distance
    local ground = getGround(x, z, playerPos.Y)
    local foot = ground and ground.Position or Vector3.new(x, playerPos.Y, z)

    if Config.range2(foot.X, foot.Z) > Config.MAX_RENDER_DISTANCE ^ 2 then return nil end
    local top = foot + Vector3.new(randf(-28, 28), Config.THUNDER_BOLT_HEIGHT, randf(-28, 28))
    local main = channel(top, foot, quality == "Low" and 4 or 5, 22, 0)
    local paths = { main }
    local forks = quality == "High" and 5 or quality == "Low" and 1 or 3
    if Config.lightStyle == "Single bolt" then forks = 0
    elseif Config.lightStyle == "Branching" then forks = forks + 2 end
    for i = 1, forks do
        local idx = math.random(math.floor(#main * 0.42), math.floor(#main * 0.91))
        local root = main[idx]
        local reach = randf(10, 28) * (i % 2 == 0 and -1 or 1)
        local tip = root + Vector3.new(-dz * reach, -randf(9, 36), dx * reach)
        if tip.Y < foot.Y + 2 then tip = Vector3.new(tip.X, foot.Y + 2, tip.Z) end
        paths[#paths + 1] = channel(root, tip, 3, 4.5, (idx - 1) / (#main - 1))
    end
    return { paths = paths, age = 0, foot = foot }
end

local function drawBolt(bolt, dt, camera)
    if Config.range2(bolt.foot.X, bolt.foot.Z) > Config.MAX_RENDER_DISTANCE ^ 2 then return false end
    bolt.age = bolt.age + dt
    local age = bolt.age
    local fadeSeconds = Config.LIGHTNING_FADE_MS / 1000
    if age >= 0.055 + fadeSeconds then return false end
    local light = (1 - math.max(0, age - 0.055) / fadeSeconds) ^ 2
    if light * visibility * 255 < 0.5 then return false end
    for j, path in ipairs(bolt.paths) do
        local main = j == 1
        local growth = math.clamp((age - path.offset * 0.055) / (main and 0.055 or 0.075), 0, 1)
        local refresh = false
        if elapsed >= path.refresh then
            refresh = not path.eye or (frameCamera - path.eye).Magnitude > 0.08 or elapsed >= (path.expire or 0)
            if refresh then
                path.eye, path.expire = frameCamera, elapsed + 0.35
                path.blocked = {}
            end
            path.refresh = elapsed + 0.09
        end
        local prev, ok = project(path[1])
        for i = 2, 1 + math.floor(growth * (#path - 1)) do
            local cur, visible = project(path[i])
            if visible and ok then
                if refresh or path.blocked[i] == nil then
                    path.blocked[i] = isOccluded((path[i] + path[i - 1]) * 0.5, camera)
                end
                if not path.blocked[i] then
                    local z1, z2 = Config.depthAt(path[i - 1]), Config.depthAt(path[i])
                    local t = (i - 1) / (#path - 1)
                    local a = light * (main and 1 or (1 - t * 0.86) * 0.74)
                    if main and quality ~= "Low" then stroke(prev, cur, Config.boltGlow or corona, math.floor(9 * size + 0.5), a * 0.23, z1, z2) end
                    if main or quality == "High" then stroke(prev, cur, Config.boltInner or filament, main and 5 or 2, a * 0.55, z1, z2) end
                    stroke(prev, cur, Config.boltCore or COL_BOLT_CORE, main and math.max(2, math.floor(2.5 * size + 0.5)) or 1, a, z1, z2)
                end
            end
            prev, ok = cur, visible
        end
    end
    return true
end

local function triggerFlash()
    if not Config.THUNDER_FLASH_ENABLED then return end
    if not flashSquare then
        flashSquare = Drawing.new("Square")
        flashSquare.Filled = true
        flashSquare.Color = Color3.fromRGB(255, 255, 255)
        flashSquare.Transparency = 1
        flashSquare.Visible = false
    end
    flashAge = 0
end

local function updateFlash(dt, viewportSize)
    if flashAge < 0 then return end
    flashAge = flashAge + dt
    if not Config.THUNDER_FLASH_ENABLED or flashAge >= Config.THUNDER_FLASH_DURATION then
        flashSquare.Visible = false
        flashAge = -1
        return
    end
    local t = flashAge / Config.THUNDER_FLASH_DURATION

    local alpha = (1 - t) * Config.THUNDER_FLASH_MAX_ALPHA
    flashSquare.Color = Config.boltCore or COL_BOLT_CORE
    flashSquare.Size = viewportSize
    flashSquare.Position = Vector2.new(0, 0)
    flashSquare.Transparency = opacity(alpha)
    flashSquare.Visible = true
end

local function tickThunder(dt, camPos, camera, target)

    if Config.thunderRain then tickRain(dt, camPos, camera, target) end

    nextBoltTimer = nextBoltTimer - dt
    if nextBoltTimer <= 0 then
        local playerPos = frameCenter
        if playerPos then
            local strike = spawnBolt(playerPos)
            if strike then
                activeBolts[#activeBolts + 1] = strike
                triggerFlash()
            end
        end
        nextBoltTimer = randf(Config.THUNDER_BOLT_MIN_INTERVAL, Config.THUNDER_BOLT_MAX_INTERVAL)
    end

    for i = #activeBolts, 1, -1 do
        local alive = drawBolt(activeBolts[i], dt, camera)
        if not alive then
            table.remove(activeBolts, i)
        end
    end

    updateFlash(dt, camera.ViewportSize)
end

local honey = Color3.fromRGB(255, 183, 56)
local lime = Color3.fromRGB(197, 255, 104)
local gold = Color3.fromRGB(255, 226, 109)
local flyAnchor
local flyBaseY, flyTargetY, nextFloorCheck
local floorRay = Vector3.new(0, -96, 0)

local function flightLevel(center, dt)
    if flyAnchor and Config.levelTime == elapsed then return flyBaseY end
    Config.levelTime = elapsed
    if not flyAnchor then
        flyAnchor = center
        nextFloorCheck = 0
        flyBaseY, flyTargetY = nil, nil
    end
    if elapsed >= nextFloorCheck then
        nextFloorCheck = elapsed + 0.2
        local floor = raycastVisible(center, floorRay, groundParams)
        if floor then
            flyTargetY = floor.Position.Y + 3
        elseif not flyTargetY or math.abs(center.Y - flyTargetY) > 96 then
            flyTargetY = center.Y
        end
        if not flyBaseY or math.abs(flyTargetY - flyBaseY) > 24 then
            flyBaseY = flyTargetY
        end
    end
    flyBaseY = flyBaseY + (flyTargetY - flyBaseY) * math.min(1, dt * 5)
    return flyBaseY
end
local function createFirefly(i)
    local width = Config.FIREFLY_RADIUS * 2
    return {
        x = ((i * 0.754877666) % 1 - 0.5) * width,
        z = ((i * 0.569840291) % 1 - 0.5) * width,
        height = randf(-0.65, 5.4),
        phase = randf(0, 6.283),
        rate = randf(0.52, 1.14),
        pulse = randf(1.4, 2.85),
        radius = randf(1.45, 2.35),
        color = i % 5 == 0 and lime or i % 3 == 0 and honey or gold,
        check = 0
    }
end

local function tickFireflies(dt, camPos, camera)
    local center = frameCenter
    if not center then return end
    local cy = flightLevel(center, dt)
    local radius = Config.FIREFLY_RADIUS
    local width = radius * 2
    local cx, cz = center.X, center.Z
    local ox, oz = flyAnchor.X - cx, flyAnchor.Z - cz
    local ax, ay, az = cx - camPos.X, cy - camPos.Y, cz - camPos.Z
    local low, high = quality == "Low", quality == "High"
    local sin, cos = math.sin, math.cos
    local maxRange = Config.MAX_RENDER_DISTANCE ^ 2
    for _, f in ipairs(fireflies) do
        local t = elapsed * f.rate + f.phase
        local x = (ox + f.x + 1.85 * sin(t) + radius) % width - radius
        local z = (oz + f.z + 1.65 * cos(t * 0.78) + radius) % width - radius
        local edge = radius - math.max(math.abs(x), math.abs(z))
        local dx, dz = ax + x, az + z
        if edge > 0.08 and (not viewX or dx * viewX + dz * viewZ + ay * viewY > -7 * math.abs(viewY)) then
            local y = f.height + 0.72 * sin(t * 1.42)
            local dy = ay + y
            local dist2 = dx * dx + dy * dy + dz * dz
            if dist2 > 0.36 and x * x + z * z < maxRange and inFront(dx, dy, dz) then
                local pos, sc, visible
                if fast then
                    sc, visible = screenXYZ(dx, dy, dz)
                else
                    pos = Vector3.new(cx + x, cy + y, cz + z)
                    sc, visible = Config.projectVisible(pos)
                end
                if visible then
                    if elapsed >= f.check or not f.lastSeen or elapsed - f.lastSeen > 0.08 then
                        f.blocked = isOccluded(pos or Vector3.new(cx + x, cy + y, cz + z), camera)
                        f.check = elapsed + (low and 0.28 or 0.18) + 0.045 * f.rate
                    end
                    f.lastSeen = elapsed
                    if not f.blocked then
                        Config.drawDepth = Config.depthDelta(dx, dy, dz)
                        local pulse = 0.5 + 0.5 * sin(elapsed * f.pulse + f.phase)
                        local light = (0.44 + 0.56 * pulse * pulse) * math.min(1, edge / 3, dist2 / 4)
                        local r = size * f.radius * math.clamp(24 / (math.sqrt(dist2) + 6), 0.72, 1.72)
                        if high and light > 0.55 then dot(sc, r * 5.2, f.color, light * 0.085) end
                        if not low then dot(sc, r * (2.35 + 0.7 * pulse), f.color, light * 0.27) end
                        dot(sc, r, f.color, light)
                        if not low and r > 1.5 then dot(sc, r * 0.53, COL_FIREFLY_CORE, light) end
                    end
                end
            end
        end
    end
end

local field = {}
local fieldRange, fieldMode
local fieldCredits = 0
local function distantWeather(camera, cam, dt)
    local limit = Config.MAX_RENDER_DISTANCE
    local center = frameCenter
    local mode = Config.Mode
    local flies = mode == "Fireflies"
    local petals = mode == "Blossoms"
    local rain = not flies and not snowy()
    local start = flies and 18 or petals and 24 or mode == "Drizzle" and 25 or 36
    if not center or limit < start + 6 then return end
    if fieldRange ~= limit or fieldMode ~= mode then
        fieldRange, fieldMode = limit, mode
        field = {}
    end
    local high, low = quality == "High", quality == "Low"
    local count = math.floor((high and 92 or low and 32 or 62) * math.min(1.3, density ^ 0.5))
    -- Add a bounded third layer without spreading the inner drops thinner.
    local innerCount = count
    if limit > 300 then count = count + math.floor(count * 0.65) end
    local rate = high and 4 or low and 2 or 3
    fieldCredits = math.min(rate, fieldCredits + dt * 60 * rate)
    local budget = math.floor(fieldCredits)
    fieldCredits = fieldCredits - budget
    local middleLimit = math.min(limit, 300)
    local mid = math.min(middleLimit, math.max(start * 2.2, math.sqrt(start * middleLimit)))
    local range2 = limit * limit
    local cx, cz = center.X, center.Z
    local px, py, pz = cam.X, cam.Y, cam.Z
    local falling = mode == "Blizzard" and 24 or Config.SNOW_SPEED
    local speed = rain and (mode == "Drizzle" and 31 or mode == "Thunder" and 85 or 57) or falling
    local height = flies and 0 or petals and 29 or rain and 68 or 52
    local color = flies and gold or petals and blush or rain and COL_RAIN or COL_SNOW_CORE
    local tail = rain and rainDir * (Config.RAIN_LENGTH * size * 1.42)
    for i = 1, count do
        local f = field[i]
        if not f or f.far ~= (i > innerCount) then
            local outer = i % 2 == 0 and middleLimit > mid * 1.15
            local span = i > innerCount and limit or (outer and middleLimit or mid)

            local k = i > innerCount and i or math.ceil(i / 2)
            local w = span * 2
            f = { far = i > innerCount, span = span, x = cx + w * ((k * 0.754877666 + (i % 2) * 0.31) % 1 - 0.5),
               z = cz + w * ((k * 0.569840291 + (i % 2) * 0.19) % 1 - 0.5),
               phase = (i * 0.618034) % 1, rate = 0.78 + 0.44 * ((i * 0.35425) % 1),
               nextCheck = 0, floorAt = 0 }
            field[i] = f
        end
        local r = f.span
        local x, z = f.x, f.z
        if math.abs(x - cx) > r or math.abs(z - cz) > r then
            x = cx + (x - cx + r) % (2 * r) - r
            z = cz + (z - cz + r) % (2 * r) - r
            f.x, f.z, f.ground, f.nextCheck, f.floorAt = x, z, nil, 0, 0
        end
        local dx, dz = x - px, z - pz
        local d2 = Config.range2(x, z)
        if d2 > start * start and d2 < range2 and
           (not viewX or dx * viewX + dz * viewZ + viewY * (center.Y - py) + math.abs(viewY) * (height + 20) > -6) then
            if budget > 0 and elapsed >= f.floorAt then
                local hit = getGround(x, z, center.Y)
                f.ground = hit and hit.Position.Y or f.ground or center.Y - 3
                f.floorAt = elapsed + 7 + f.phase * 4
                budget = budget - 1
            end
            if f.ground and (not f.blocked or elapsed >= f.nextCheck) then
                local t = elapsed * f.rate
                local y, fade
                if flies then
                    y = f.ground + 2 + f.phase * 12 + 1.1 * math.sin(t)
                    x = x + 2 * math.cos(t * 0.76)
                    fade = 0.55 + 0.45 * math.sin(t * 2.1 + f.phase * 6) ^ 2
                else
                    local phase = f.phase + t * speed / height
                    local cycle = math.floor(phase)
                    local u = phase - cycle
                    if f.cycle ~= cycle then
                        f.cycle = cycle
                        f.sx = randf(-1, 1) * math.min(r * 0.12, 15)
                        f.sz = randf(-1, 1) * math.min(r * 0.12, 15)
                        f.nextCheck = 0
                    end
                    x, z = x + f.sx, z + f.sz
                    y = f.ground + height * (1 - u)
                    fade = math.min(1, u * 9, (1 - u) * 12)
                    if rain and landings and u > 0.93 then
                        local impact = Vector3.new(x + 0.5 * height * rainDir.X, f.ground + 0.04, z + 0.5 * height * rainDir.Z)
                        local p, ok = project(impact)
                        local d = (impact - frameCamera).Magnitude
                        local radius = math.sqrt(Config.range2(impact.X, impact.Z))
                        if ok and radius < limit and f.nextCheck > 0 and not f.blocked and elapsed - f.nextCheck < 0.12 then
                            Config.drawDepth = Config.depthAt(impact)
                            local age = (u - 0.93) / 0.07
                            local r = math.max(4.5, (fast and focus or 600) * 0.9 / math.max(1, d)) * math.sqrt(age)
                            local col = COL_SPLASH
                            for k = 0, 5 do
                                local a = k * math.pi / 3
                                local b = (k + 1) * math.pi / 3
                                stroke(Vector2.new(p.X + math.cos(a) * r, p.Y + math.sin(a) * r * 0.28),
                                    Vector2.new(p.X + math.cos(b) * r, p.Y + math.sin(b) * r * 0.28), col, 1, 0.9 * (1 - age) * math.min(1, (limit - radius) / (limit * 0.15)))
                            end
                        end
                    end
                    if rain then
                        x = x + (u - 0.5) * height * rainDir.X
                        z = z + (u - 0.5) * height * rainDir.Z
                    else
                        x = x + (mode == "Blizzard" and (u - 0.5) * 26 or 2 * math.sin(t + f.phase * 6))
                    end
                end

                dx, dz = x - px, z - pz
                local dy = y - py
                local dist2 = dx * dx + dy * dy + dz * dz
                local radius2 = Config.range2(x, z)
                if radius2 < range2 and inFront(dx, dy, dz) then
                    local pos, sc, visible
                    if fast then
                        sc, visible = screenXYZ(dx, dy, dz)
                    else
                        pos = Vector3.new(x, y, z)
                        sc, visible = Config.projectVisible(pos)
                    end
                    if visible then
                        if elapsed >= f.nextCheck and budget > 0 then
                            f.blocked = isOccluded(pos or Vector3.new(x, y, z), camera)
                            f.nextCheck = elapsed + (rain and 0.2 or flies and 0.52 or 0.37) + 0.1 * f.phase
                            budget = budget - 1
                        end
                        if f.nextCheck > 0 and not f.blocked and elapsed - f.nextCheck < 0.12 then
                            local dist = math.sqrt(dist2)
                            local radius = math.sqrt(radius2)
                            local edge = r - math.max(math.abs(f.x - cx), math.abs(f.z - cz))
                            local a = fade * math.min(1, edge / (0.09 * r), (limit - radius) / (0.12 * limit), (radius - start) / 7)
                            if a > 0.04 then
                                Config.drawDepth = Config.depthDelta(dx, dy, dz)
                                if rain then
                                    local b, ok
                                    if fast then b, ok = screenXYZ(dx + tail.X, dy + tail.Y, dz + tail.Z)
                                    else b, ok = Config.projectVisible(pos + tail) end
                                    if ok then
                                        local ux, uy = b.X - sc.X, b.Y - sc.Y
                                        local len2 = ux * ux + uy * uy
                                        local minLen = (mode == "Drizzle" and 3.2 or 6) * size
                                        if len2 > 0.0225 and len2 < minLen * minLen then
                                            local len = math.sqrt(len2)
                                            b = Vector2.new(sc.X + ux * minLen / len, sc.Y + uy * minLen / len)
                                        end
                                        stroke(sc, b, color, 1, a * 0.9, Config.drawDepth, Config.depthDelta(dx + tail.X, dy + tail.Y, dz + tail.Z))
                                    end
                                else
                                    local rad = size * math.clamp(1.9 - dist * 0.0025, 1.15, 1.75)
                                    if flies and high and a > 0.7 then dot(sc, rad * 2.8, honey, a * 0.2) end
                                    if petals then blossom(sc, rad * 2.3, t, a)
                                    else dot(sc, rad, color, a * 0.95) end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

local function clearDrops()
    for _, d in ipairs(drops) do
        if d.Line then pcall(function() d.Line:Remove() end) end
    end
    for _, line in ipairs(Config.spareRain) do pcall(function() line:Remove() end) end
    drops, Config.spareRain = {}, {}
end

local function clearFlakes()
    s_flakes = {}
end

local function clearFireflies()
    flyAnchor = nil
    fireflies = {}
end

ensureDropsCount = function(target)
    local cur = #drops
    if cur < target then
        for i = cur + 1, math.min(target, cur + 12) do
            drops[i] = createDrop(i)
        end
    elseif cur > target then
        for i = cur, target + 1, -1 do
            local d = drops[i]
            if d and d.Line then
                if #Config.spareRain < 64 then
                    if d.Showing then d.Line.Visible = false end
                    Config.spareRain[#Config.spareRain + 1] = d.Line
                else
                    pcall(function() d.Line:Remove() end)
                end
            end
            drops[i] = nil
        end
    end
end

local function ensureFlakesCount(target)
    local cur = #s_flakes
    if cur < target then
        for i = cur + 1, math.min(target, cur + 12) do
            s_flakes[i] = createFlake(i)
        end
    elseif cur > target then
        for i = cur, target + 1, -1 do
            s_flakes[i] = nil
        end
    end
end

local function ensureFirefliesCount(target)
    local cur = #fireflies
    if cur < target then
        for i = cur + 1, math.min(target, cur + 12) do
            fireflies[i] = createFirefly(i)
        end
    elseif cur > target then
        for i = cur, target + 1, -1 do
            fireflies[i] = nil
        end
    end
end

function Config.initStarfall()
    local sin, cos, V = math.sin, math.cos, Vector2.new
    local stars = {}
    local ice = Color3.fromRGB(178, 211, 255)
    local core = Color3.fromRGB(255, 251, 232)
    local remaining = 0
    function Config.switchStars(value)
        Config.stars = value
        stars = {}
        remaining = 0
    end
    function Config.setInterval(seconds)
        if Config.interval then remaining = remaining * seconds / Config.interval end
        Config.interval = seconds
    end
    local function meteor(view)
        if not viewX then return end
        local fx, fz = forwardX or 0, forwardZ or -1
        local right = Vector3.new(-fz, 0, fx)
        local up = Vector3.new(-fx * viewY, math.sqrt(math.max(0, 1 - viewY * viewY)), -fz * viewY)
        local look = Vector3.new(viewX, viewY, viewZ)
        local slope = tanY and tanY / 1.09 or 0.70
        local width = slope * view.X / math.max(view.Y, 1)
        local sign = math.random() < 0.5 and 1 or -1
        local fall = randf(0.25, 0.51) * slope
        for i = 1, 3 do
            local start = look + right * (sign * randf(-0.85, 0.05) * width) + up * (randf(0.54, 0.91) * slope)
            local path = right * (sign * randf(0.39, 0.78) * width) - up * fall
            if start.Y > 0.025 and not raycastVisible(frameCamera, start * 900, occlusionParams) then
                stars[#stars + 1] = { origin = start, path = path, u = 0, life = randf(0.78, 1.06), check = 0 }
                return
            end
        end
    end
    function Config.starfall(dt, view)
        remaining = remaining - dt
        if remaining <= 0 then
            meteor(view)
            if Config.starStyle == "Meteor shower" then
                meteor(view)
                if quality == "High" then meteor(view) end
            end
            remaining = Config.interval * randf(0.8, 1.2)
        end
        for i = #stars, 1, -1 do
            local s = stars[i]
            s.u = s.u + dt * Config.starSpeed / s.life
            local u = s.u
            if u >= 1 then
                table.remove(stars, i)
            else
                local dir = s.origin + s.path * u
                if elapsed >= s.check then
                    s.blocked = raycastVisible(frameCamera, dir * 900, occlusionParams) ~= nil
                    s.check = elapsed + 0.08
                end
                if not s.blocked and dir.Y > 0 then
                    local pos = frameCamera + dir * 900
                    local head, ok = project(pos)
                    if ok then
                        local a = math.min(1, u * 8, (1 - u) * 4, dir.Y * 12)
                        local prev, prevDepth = head, Config.depthAt(pos)
                        Config.drawDepth = prevDepth
                        local trail = math.min(u, Config.starStyle == "Long trails" and 0.62 or 0.32)
                        for j = 1, 9 do
                            local point = pos - s.path * (100 * trail * j)
                            local tail, visible = project(point)
                            local tailDepth = Config.depthAt(point)
                            if not visible then break end
                            stroke(prev, tail, j < 3 and core or ice, j < 3 and 2 or 1, a * (1 - j / 10) ^ 1.35, prevDepth, tailDepth)
                            prev, prevDepth = tail, tailDepth
                        end
                        dot(head, 7 * size, ice, a * 0.13)
                        dot(head, 3.6 * size, ice, a * 0.48)
                        dot(head, 1.9 * size, core, a)
                    end
                end
            end
        end
    end
end
Config.initStarfall()

function Config.initLayers()
    local sin, cos, min, max, abs, sqrt = math.sin, math.cos, math.min, math.max, math.abs, math.sqrt
    local V, P, rgb = Vector2.new, Vector3.new, Color3.fromRGB
    local tau = math.pi * 2
    local ink, ivory = rgb(26, 21, 49), rgb(255, 248, 217)
    Config.markColor, Config.veinColor = ivory, ink
    local wings = {
        { rgb(87, 205, 255), rgb(63, 102, 232), rgb(158, 248, 254) },
        { rgb(255, 164, 68), rgb(209, 69, 38), rgb(255, 222, 115) },
        { rgb(195, 147, 255), rgb(127, 78, 212), rgb(255, 213, 244) },
        { rgb(72, 228, 190), rgb(22, 137, 158), rgb(192, 255, 209) }
    }
    local foliage = {
        { rgb(247, 117, 40), rgb(183, 58, 25), rgb(255, 186, 65) },
        { rgb(255, 190, 48), rgb(228, 118, 17), rgb(255, 228, 110) },
        { rgb(222, 64, 44), rgb(144, 38, 44), rgb(255, 130, 68) }
    }
    local mist = rgb(200, 235, 253)
    local sky = { rgb(226, 241, 255), rgb(188, 216, 255), rgb(248, 251, 255) }
    Config.accents = { Butterflies = wings, Leaves = foliage, Trails = { { mist } }, Twinkle = { sky } }
    local bugs, leaves, trails, field, nearby = {}, {}, {}, {}, {}
    local lastX, lastY, lastZ, lastFov
    local nextCheck = 0
    -- Share one budget. Pick the most overdue visible sample so a busy
    -- foreground cannot permanently starve the sky on slower frames.
    local pending, age, rayX, rayY, rayZ, delay
    local function clearView(item, x, y, z, interval)
        if elapsed >= nextCheck then
            local overdue = elapsed - (item.check or 0)
            if overdue >= 0 and (not pending or overdue > age) then
                pending, age, rayX, rayY, rayZ, delay = item, overdue, x, y, z, interval
            end
        end
        return item.clear
    end
    local function checkOne()
        if pending and elapsed >= nextCheck then
            pending.clear = not raycastVisible(frameCamera, P(rayX, rayY, rayZ), occlusionParams)
            pending.check = elapsed + delay
            nextCheck = elapsed + (quality == "Low" and 0.032 or 0.016)
        end
        pending = nil
    end
    local function locate(item, x, y, z, interval)
        if Config.range2(x, z) > Config.MAX_RENDER_DISTANCE ^ 2 then return end
        local dx, dy, dz = x - frameCamera.X, y - frameCamera.Y, z - frameCamera.Z
        if not inFront(dx, dy, dz) then return end
        local sc, ok
        if fast then sc, ok = screenXYZ(dx, dy, dz) else sc, ok = Config.projectVisible(P(x, y, z)) end
        if not ok or not sc then return end
        local d = sqrt(dx * dx + dy * dy + dz * dz)
        if d > 1 and clearView(item, dx, dy, dz, interval) then
            Config.drawDepth = Config.depthDelta(dx, dy, dz)
            return sc, d
        end
    end
    local function face(a, b, c, tint, alpha)
        if Config.maskTriangle(a, b, c) then return end
        local tri = getTri()
        tri.PointA, tri.PointB, tri.PointC = a, b, c
        paint(tri, triStyle[activeTris], tint, alpha)
    end
    local forewing = {
        0, -0.16, 0.32, -0.46, 0.67, -0.71, 0.97, -0.78,
        1.04, -0.64, 0.97, -0.37, 0.82, -0.12, 0.58, 0.10,
        0, 0.09, 0.48, -0.19, 0.87, -0.51,
    }
    local hindwing = {
        0, 0.02, 0.51, -0.11, 0.77, 0.08, 0.82, 0.27,
        0.73, 0.43, 0.62, 0.41, 0.48, 0.60, 0.40, 0.56,
        0.28, 0.66, 0, 0.26, 0.37, 0.27,
    }
    -- Four numbers per face: three vertex indices, then a palette slot.
    local foreFaces = {
        1, 2, 10, 3, 2, 3, 10, 3, 3, 11, 10, 1, 3, 4, 11, 2, 4, 5, 11, 2,
        5, 6, 11, 2, 11, 6, 10, 1, 6, 7, 10, 1, 7, 8, 10, 1, 8, 9, 10, 1, 9, 1, 10, 1,
    }
    local hindFaces = {
        1, 2, 11, 1, 2, 3, 11, 1, 3, 4, 11, 1, 4, 5, 11, 2, 5, 6, 11, 2,
        6, 7, 11, 2, 7, 8, 11, 2, 8, 9, 11, 2, 9, 10, 11, 1, 10, 1, 11, 1,
    }
    local foreSmall = { 1, 3, 6, 1, 3, 4, 6, 2, 1, 6, 8, 1, 1, 8, 9, 1 }
    local hindSmall = { 1, 2, 4, 1, 1, 4, 7, 1, 1, 7, 9, 2, 1, 9, 10, 2 }
    local projected = {}

    local function butterfly(p, r, lean, bank, beat, glide, palette, alpha)
        local rightX, rightY = r * cos(lean), r * sin(lean)
        local fold = 0.66 + 0.62 * sin(beat) + 0.07 * sin(2 * beat + 0.3)
        fold = fold + (0.18 - fold) * glide
        local lag = (1 - glide) * 0.18 * cos(beat)
        local detailed = quality ~= "Low" and r >= 9
        local width, lift

        local function point(u, v)
            local x, y = u * width, v - u * lift
            return V(p.X + rightX * x - rightY * y, p.Y + rightY * x + rightX * y)
        end
        local function wing(shape, faces, side, angle)
            local tilted = angle + side * bank
            width, lift = side * max(0.07, cos(tilted)), 0.38 * sin(tilted)
            for k = 1, #shape, 2 do
                projected[(k + 1) / 2] = point(shape[k], shape[k + 1])
            end
            for k = 1, #faces, 4 do
                face(projected[faces[k]], projected[faces[k + 1]], projected[faces[k + 2]],
                    palette[faces[k + 3]], alpha)
            end
        end
        local function fleck(u, v, w, h)
            face(point(u - w, v + h), point(u + w, v - h), point(u + w, v + h), Config.markColor, alpha)
        end

        for side = -1, 1, 2 do
            wing(hindwing, detailed and hindFaces or hindSmall, side, fold - lag)
            if detailed and abs(width) * r > 6 and Config.markings then
                fleck(0.70, 0.30, 0.043, 0.035)
            end
            wing(forewing, detailed and foreFaces or foreSmall, side, fold)
            if detailed and abs(width) * r > 6 then
                if Config.veins then
                    stroke(projected[1], projected[10], Config.veinColor, 1, alpha * 0.8)
                    stroke(projected[10], projected[3], Config.veinColor, 1, alpha * 0.62)
                    stroke(projected[10], projected[7], Config.veinColor, 1, alpha * 0.62)
                end
                if Config.markings then
                    fleck(0.90, -0.66, 0.055, 0.036)
                    if r > 13 then fleck(0.965, -0.55, 0.032, 0.029) end
                end
            end
        end

        width, lift = 1, 0
        stroke(point(0, -0.25), point(0, 0.44), ink, max(1, r * 0.10), alpha)
        dot(point(0, -0.23), max(0.7, r * 0.082), ink, alpha)
        if detailed and r > 13 then
            local head = point(0, -0.28)
            stroke(head, point(-0.14, -0.50), ink, 1, alpha)
            stroke(head, point(0.14, -0.50), ink, 1, alpha)
        end
    end

    local spawnAngles = { -0.45, 0.52, 2.83, -1.89 }
    local function nextLeg(b)
        local angle = randf(0, tau)
        local radius = b.roam * randf(0.30, 1)
        b.fromX, b.fromZ = b.toX, b.toZ
        b.toX, b.toZ = cos(angle) * radius, sin(angle) * radius
        b.bend = randf(-0.48, 0.48)
        b.arc = randf(0.22, 0.85)
        b.duration = randf(1.0, 2.2)
        b.rest = randf(0.28, 1.15)
        b.age = 0
    end

    local function flight(dt, base)
        local count = density < 1 and 2 or density > 1 and 4 or 3
        local span = min(20, Config.MAX_RENDER_DISTANCE * 0.95)
        local cx, cz = frameCenter.X, frameCenter.Z
        for i = #bugs, count + 1, -1 do bugs[i] = nil end
        for i = 1, count do
            local b = bugs[i]
            if not b or b.span ~= span then
                local angle = spawnAngles[i] + randf(-0.10, 0.10)
                local fx, fz = forwardX or 0, forwardZ or -1
                local distance = span * (i == 1 and 0.43 or 0.63)
                b = {
                    x = cx + distance * (fx * cos(angle) - fz * sin(angle)),
                    z = cz + distance * (fz * cos(angle) + fx * sin(angle)),
                    span = span, roam = min(3.8, span * 0.25), toX = 0, toZ = 0,
                    phase = randf(0, tau), beat = randf(0, tau), tempo = randf(4.2, 5.6),
                    height = randf(0.2, 2.4), lean = 0,
                }
                nextLeg(b)
                b.age = randf(0, b.duration)
                bugs[i] = b
            end
            b.age = b.age + dt
            if b.age >= b.duration + b.rest then
                local carry = b.age - b.duration - b.rest
                nextLeg(b)
                b.age = carry
            end
            local t = min(1, b.age / b.duration)
            local u = t * t * (3 - 2 * t)
            local pulse = 4 * u * (1 - u)
            local ex, ez = b.toX - b.fromX, b.toZ - b.fromZ
            local time = elapsed + b.phase
            local ox = b.fromX + ex * u - ez * b.bend * pulse + 0.23 * sin(2.6 * time)
            local oz = b.fromZ + ez * u + ex * b.bend * pulse + 0.19 * cos(2.1 * time)
            local dx = (b.x - cx + ox + span) % (2 * span) - span
            local dz = (b.z - cz + oz + span) % (2 * span) - span
            local du = 6 * t * (1 - t) / b.duration
            local turn = 4 * (1 - 2 * u) * b.bend
            local vx, vz = du * (ex - ez * turn), du * (ez + ex * turn)
            local lateral = (forwardX or 0) * vz - (forwardZ or -1) * vx
            local aim = math.clamp(0.17 * lateral, -0.95, 0.95) + 0.08 * sin(time * 1.8)
            b.lean = b.lean + (aim - b.lean) * (1 - math.exp(-6 * dt))
            local glide = pulse * pulse * 0.83
            b.beat = (b.beat + tau * dt * b.tempo * (1 - 0.48 * glide)) % tau
            local y = base + b.height + b.arc * pulse + 0.28 * sin(2.1 * time)
                -0.055 * cos(b.beat) * (1 - glide)

            local wx, wz = cx + dx, cz + dz
            if b.lastX and (abs(wx - b.lastX) > span or abs(wz - b.lastZ) > span) then
                b.clear, b.check = nil, 0
            end
            b.lastX, b.lastZ = wx, wz
            local fade = min(1, (span - max(abs(dx), abs(dz))) / 3)
            if Config.insects[i].on and fade > 0.02 then
                local sc, d = locate(b, wx, y, wz, 0.24)
                if sc then
                    local r = math.clamp(325 / (d + 3), 6, 28) * size
                    local bank = 0.15 * b.lean + 0.07 * sin(time * 1.9)
                    butterfly(sc, r, b.lean, bank, b.beat, glide,
                        Config.insects[i].colors, fade * min(1, d - 1))
                end
            end
        end
    end

    local function maple(p, r, spin, tilt, palette, a)
        local u, v = cos(spin) * r, sin(spin) * r
        local function at(x, y)
            return V(p.X + u * x * tilt - v * y, p.Y + v * x * tilt + u * y)
        end
        local base, tip = at(0, 0.51), at(0, -1.03)
        local detail = r >= 6 and quality ~= "Low"
        for side = -1, 1, 2 do
            local tint = side < 0 and palette[1] or palette[2]
            local neck, point = at(side * 0.33, -0.36), at(side * 0.88, -0.55)
            face(base, tip, neck, tint, a)
            face(base, neck, point, side < 0 and palette[3] or palette[1], a)
            if detail then
                local cut, edge = at(side * 0.59, 0.04), at(side * 0.91, 0.24)
                face(base, point, cut, tint, a)
                face(base, cut, edge, side < 0 and palette[1] or palette[2], a)
            else
                face(base, point, at(side * 0.61, 0.27), tint, a)
            end
        end
        stroke(base, at(-0.1, 0.94), palette[2], 1, a)
        if detail then stroke(base, at(0, -0.64), palette[3], 1, a * 0.7) end
    end
    local function autumn(dt, base)
        local n = math.floor(density * (quality == "Low" and 14 or quality == "High" and 30 or 23))
        local span = min(33, Config.MAX_RENDER_DISTANCE)
        local cx, cz = frameCenter.X, frameCenter.Z
        for i = #leaves, n + 1, -1 do leaves[i] = nil end
        for i = 1, n do
            local l = leaves[i]
            if not l or l.span ~= span or l.age > l.life + 0.94 then
                local life = randf(4.8, 7.4)
                l = { x = cx + span * randf(-1, 1), z = cz + span * randf(-1, 1), span = span,
                    age = l and 0 or life * ((i * 0.618034) % 1), life = life, height = randf(13, 24),
                    ground = base - 2.92, phase = randf(0, tau), spin = randf(1.6, 3.1), tone = foliage[math.random(3)] }
                leaves[i] = l
            end
            l.age = l.age + dt
            local fade = l.age - l.life
            if landings or fade < 0 then
                local t = min(l.age, l.life)
                local a = t * l.spin + l.phase
                if fade < 0 then
                    l.x = l.x + dt * (1.46 + gustDirX * gustIntensity * 0.48)
                    l.z = l.z + dt * (0.51 + gustDirZ * gustIntensity * 0.48)
                end
                local dx = (l.x - cx + 1.45 * sin(a) + span) % (span * 2) - span
                local dz = (l.z - cz + 1.21 * cos(a * 0.71) + span) % (span * 2) - span
                local x, z = cx + dx, cz + dz
                if not l.floorChecked and fade >= -0.42 and elapsed >= nextCheck then
                    l.floorChecked = true
                    local h = Workspace:Raycast(P(x, base + 2, z), P(0, -18, 0), groundParams)
                    if h then l.target = h.Position.Y + 0.065 end
                    nextCheck = elapsed + 0.018
                end
                if l.target then
                    l.ground = l.ground + (l.target - l.ground) * min(1, dt / max(dt, -fade))
                end
                local y = l.ground + (1 - t / l.life) * l.height + min(1, l.life - t) * 0.39 * sin(2 * a)
                local sc, d = locate(l, x, y, z, 0.58)
                if sc then
                    local alpha = min(1, l.age * 2, (span - max(abs(dx), abs(dz))) * 0.48, 1 - max(0, fade) / 0.94, d - 1)
                    local settle = math.clamp((fade + 0.17) * 4, 0, 1)
                    local spin = 0.93 * sin(a) + 0.55 * a
                    spin = spin + ((math.pi - spin) % math.pi - math.pi * 0.5) * settle
                    local tilt = (0.16 + 0.84 * abs(cos(a * 0.83))) * (1 - settle) + 0.32 * settle
                    maple(sc, math.clamp(168 / (d + 4), 2.6, 14) * size, spin, tilt, l.tone, alpha)
                end
            end
        end
    end
    local function breeze(dt, base)
        local n = density > 1 and 4 or density < 1 and 2 or 3
        local parts = quality == "Low" and 7 or quality == "High" and 16 or 11
        local span = min(Config.MAX_RENDER_DISTANCE, 36)
        for i = #trails, n + 1, -1 do trails[i] = nil end
        for i = 1, n do
            local w = trails[i]
            if not w or w.u >= 1 or Config.range2(w.x, w.z) > (span + 16) ^ 2 then
                local fx, fz = forwardX or 0, forwardZ or -1
                local dist = span * randf(0.36, 0.79)
                local offset = randf(-0.56, 0.56) * dist
                local angle = 0.32 + randf(-0.34, 0.34)
                local dx, dz = cos(angle), sin(angle)
                local speed = sqrt(gustDirX ^ 2 + gustDirZ ^ 2)
                if gustIntensity > 0.15 and speed > 0.1 then dx, dz = gustDirX / speed, gustDirZ / speed end
                w = { x = frameCenter.X + fx * dist - fz * offset, z = frameCenter.Z + fz * dist + fx * offset,
                    y = base + randf(-0.65, 6.7), dx = dx, dz = dz, len = min(span * 1.4, randf(25, 39)),
                    u = w and -randf(0.12, 0.75) or (i - 1) * 0.27, rate = randf(0.46, 0.70), phase = randf(0, tau) }
                trails[i] = w
            end
            w.u = w.u + dt * w.rate * (1 + 0.52 * gustIntensity)
            if w.u > 0 and w.u < 1 then
                local s = (w.u - 0.5) * w.len
                local x, z = w.x + w.dx * s, w.z + w.dz * s
                if Config.range2(x, z) < span ^ 2 and clearView(w, x - frameCamera.X, w.y - frameCamera.Y, z - frameCamera.Z, 0.36) then
                    local fade = min(1, w.u * 5, (1 - w.u) * 5) * (0.55 + 0.25 * gustIntensity)
                    local prev, prevDepth
                    for j = 0, parts do
                        local f = j / parts
                        local k = s + (f - 0.5) * w.len * 0.38
                        local arc = k * 0.38 + w.phase
                        local bend = 1.18 * sin(arc * 0.62)
                        local y = w.y + 0.56 * sin(arc) + 0.22 * sin(arc * 1.66)
                        local point = P(w.x + w.dx * k - w.dz * bend, y, w.z + w.dz * k + w.dx * bend)
                        local sc, ok = project(point)
                        local d = Config.depthAt(point)
                        if ok and prev then
                            local weight = sin(math.pi * (j - 0.5) / parts)
                            stroke(prev, sc, mist, max(1, 1.42 * size * weight), fade * weight * weight, prevDepth, d)
                        end
                        prev, prevDepth = ok and sc or nil, d
                    end
                end
            end
        end
    end
    -- Fixed sky directions keep stars in place as the camera rotates.
    local function twinkle()
        if not viewX then return end
        local n = quality == "Low" and 88 or quality == "High" and 224 or 152
        if not field[n] then
            for i = #field + 1, n do
                local y = 0.07 + 0.92 * ((i * 0.754877666) % 1)
                local h = sqrt(1 - y * y)
                local az = i * 2.399963 + randf(-0.11, 0.11)
                field[i] = { x = h * cos(az), y = y, z = h * sin(az), phase = randf(0, tau),
                    r = randf(0.74, 1.62), tint = sky[math.random(3)], rate = randf(1.3, 3.5) }
            end
        end
        if not lastX or lastFov ~= tanX or n ~= Config.skyCount or
           viewX * lastX + viewY * lastY + viewZ * lastZ < 0.995 then
            lastX, lastY, lastZ, lastFov = viewX, viewY, viewZ, tanX
            Config.skyCount = n
            local limit = tanX and 1 / sqrt(1 + tanX * tanX + tanY * tanY) - 0.125 or -0.11
            nearby = {}
            for i = 1, n do
                local s = field[i]
                if s.x * viewX + s.y * viewY + s.z * viewZ > limit then nearby[#nearby + 1] = s end
            end
        end
        for _, s in ipairs(nearby) do
            if inFront(s.x, s.y, s.z) then
                local sc, ok
                if fast then sc, ok = screenXYZ(s.x * 900, s.y * 900, s.z * 900)
                else sc, ok = Config.projectVisible(frameCamera + P(s.x, s.y, s.z) * 900) end
                if ok and clearView(s, s.x * 900, s.y * 900, s.z * 900, 1.65) then
                    Config.drawDepth = Config.depthDelta(s.x * 900, s.y * 900, s.z * 900)
                    local t = elapsed * s.rate + s.phase
                    local pulse = 0.52 + 0.32 * sin(t) + 0.16 * sin(t * 2.17)
                    local a = (0.48 + 0.52 * pulse) * min(1, s.y * 5)
                    local r = min(size, 1.3) * s.r
                    local x, y = sc.X, sc.Y
                    if s.r > 1.20 then
                        local reach = r * (2.2 + 3.1 * pulse * pulse)
                        local w = reach * 0.68
                        local core = max(0.68, r * 0.65)
                        local l, h = V(x - core, y), V(x + core, y)
                        face(l, V(x, y - reach), h, s.tint, a)
                        face(l, h, V(x, y + reach), s.tint, a)
                        stroke(V(x - w, y), V(x + w, y), s.tint, 1, a * 0.94)
                        if pulse > 0.77 and quality ~= "Low" then
                            local m = reach * 0.34
                            stroke(V(x - m, y - m), V(x + m, y + m), s.tint, 1, (pulse - 0.77) * 2.6)
                            stroke(V(x - m, y + m), V(x + m, y - m), s.tint, 1, (pulse - 0.77) * 2.6)
                        end
                    else
                        stroke(V(x - 0.6, y), V(x + 0.6, y), s.tint, 1, a)
                    end
                end
            end
        end
    end
    function Config.resetLayer(name)
        if name == "Butterflies" then bugs = {}
        elseif name == "Leaves" then leaves = {}
        elseif name == "Trails" then trails = {}
        else field, nearby, lastX = {}, {}, nil end
    end
    local function windSweep()
        local w = Config.sweep
        if not w or gustElapsed < w.time then
            local fx, fz = forwardX or 0, forwardZ or -1
            local side = (-fz * gustDirX + fx * gustDirZ) >= 0 and 1 or -1
            local d = min(randf(13, 22), Config.MAX_RENDER_DISTANCE * 0.64)
            w = { x = frameCenter.X + fx * d, y = frameCenter.Y + randf(-0.45, 3.25),
               z = frameCenter.Z + fz * d, dx = -fz * side, dz = fx * side, d = d,
               phase = randf(0, tau), rise = randf(-0.5, 1.45), duration = gustTimer + gustElapsed }
            Config.sweep = w
            local count = quality == "Low" and 2 or 3
            for i = 1, count do
                local life = min(w.duration * 0.82, randf(1.4, 2.15))
                w[i] = { start = (i - 1) / (count - 1) * (w.duration - life), life = life,
                    y = i == 1 and 0 or randf(-1.5, 1.6), len = randf(0.35, 0.69), bend = randf(0.26, 0.78) }
            end
        end
        w.time = gustElapsed
        local n = quality == "Low" and 7 or 12
        for i, r in ipairs(w) do
            local u = (gustElapsed - r.start) / r.life
            if u > 0 and u < 1 then
                local shift = (u - 0.5) * w.d * 1.94
                local y = w.y + r.y + w.rise * u
                if clearView(r, w.x + w.dx * shift - frameCamera.X, y - frameCamera.Y, w.z + w.dz * shift - frameCamera.Z, 0.4) then
                    local fade = min(1, u * 5, (1 - u) * 4) * min(1, gustIntensity * 2.5)
                    local prev, prevDepth
                    for j = 0, n do
                        local f = j / n
                        local k = shift + (f - 0.5) * r.len * w.d
                        local a = k * 0.34 + w.phase + i * 0.65
                        local h = y + r.bend * sin(a) + 0.13 * cos(a * 1.7)
                        local point = P(w.x + w.dx * k, h, w.z + w.dz * k)
                        local sc, ok = project(point)
                        local d = Config.depthAt(point)
                        if prev and ok then
                            local weight = sin(math.pi * (j - 0.5) / n)
                            stroke(prev, sc, mist, 1 + 0.46 * weight, 0.60 * fade * weight * weight, prevDepth, d)
                        end
                        prev, prevDepth = ok and sc or nil, d
                    end
                end
            end
        end
    end
    function Config.layers(dt)
        if gustActive then windSweep() end
        if Config.Butterflies or Config.Leaves or Config.Trails then
            local base = flightLevel(frameCenter, dt)
            if Config.Butterflies then flight(dt, base) end
            if Config.Leaves then autumn(dt, base) end
            if Config.Trails then breeze(dt, base) end
        end
        if Config.Twinkle then twinkle() end
        checkOne()
    end
end
Config.initLayers()

Config.layerNames = { "Butterflies", "Leaves", "Trails", "Twinkle" }
local modes = { "Rain", "Drizzle", "Thunder", "Snow", "Blizzard", "Blossoms", "Fireflies" }
local levels = { "Light", "Medium", "Heavy" }
local qualities = { "Low", "Balanced", "High" }
-- The menu remembers the requested preset immediately. The active preset is
-- swapped only at zero opacity so we never simulate two weather fields at once.
function Config.applyWeatherMode(name)
    if not name or name == Config.Mode then return end
    Config.Mode = name
    clearDrops()
    clearFireflies()
    clearFlakes()
    activeBolts = {}
    flashAge = -1
    if flashSquare then flashSquare.Visible = false end
    nextBoltTimer = randf(1.2, 2.6)
    tune()
    if Config.refreshPalette then Config.refreshPalette() end
end
function Config.finishTransition()
    Config.applyWeatherMode(Config.requestedMode or Config.Mode)
    Config.transitionProgress = Config.Mode == "None" and 0 or 1
    Config.transitionAlpha = Config.transitionProgress
    Config.weatherPaintAlpha = 1
end
function Config.stepTransition(dt)
    local target = Config.requestedMode or Config.Mode
    if not Config.smoothTransitions or not Config.Enabled then
        if target ~= Config.Mode or Config.transitionProgress ~= (Config.Mode == "None" and 0 or 1) then
            Config.finishTransition()
        end
        return
    end
    local progress = Config.transitionProgress
    if progress == nil then progress = Config.Mode == "None" and 0 or 1 end
    if target == Config.Mode and progress == (Config.Mode == "None" and 0 or 1) then return end
    local step = math.max(0, dt) * 2000 / (Config.transitionDuration or 900)
    if target ~= Config.Mode then
        if Config.Mode == "None" then
            Config.applyWeatherMode(target)
            progress = 0
        elseif step >= progress then
            step = step - progress
            Config.applyWeatherMode(target)
            progress = 0
        else
            progress = progress - step
            step = 0
        end
    end
    if target == Config.Mode then
        if Config.Mode == "None" then progress = 0
        else progress = math.min(1, progress + step) end
    end
    Config.transitionProgress = progress
    Config.transitionAlpha = progress * progress * (3 - 2 * progress)
end
local function selectMode(idx, name)
    name = name or modes[idx + 1]
    if not name or name == Config.requestedMode then return end
    Config.requestedMode = name
    if not Config.transitionReady or not Config.smoothTransitions or not Config.Enabled then
        Config.finishTransition()
    elseif Config.Mode == "None" and name ~= "None" then
        -- Starting from clear skies must wake the idle renderer immediately.
        Config.applyWeatherMode(name)
        Config.transitionProgress, Config.transitionAlpha = 0, 0
    end
end
local function selectDensity(idx, name)
    name = name or levels[idx + 1]
    density = name == "Light" and 0.55 or name == "Heavy" and 1.6 or 1
    tune()
end
local function selectQuality(idx, name)
    quality = name or qualities[idx + 1]
    tune()
end
local function setSize(v) size = math.clamp(v, 65, 180) / 100 end
local function setDistance(v)
    Config.MAX_RENDER_DISTANCE = math.clamp(v, 10, 1000)
end
local function setVisibility(v) visibility = math.clamp(v, 20, 100) / 100 end
local function setEnabled(v)
    Config.Enabled = v
    if not v and Config.transitionReady then Config.finishTransition() end
end
Config.weatherRates = { "60", "90", "120", "144", "165", "240", "Unlimited" }
do
    -- Weather drawing objects persist between updates; the overlay stays uncapped.
    local hz, phase, pending, started = 0, 0, 0, false
    function Config.setWeatherRate(_, name)
        hz = tonumber(name) or 0
        phase, started = 0, false
    end
    function Config.resetWeatherClock()
        phase, pending, started = 0, 0, false
    end
    function Config.nextWeatherStep(dt, force)
        dt = dt or 0.016
        if dt <= 0 then return end
        dt = math.min(dt, 0.1)
        pending = math.min(0.1, pending + dt)
        if started and not force and hz > 0 then
            local interval = 1 / hz
            phase = phase + dt
            if phase + 0.000000001 < interval then return end
            -- Retain fractional timing credit, but never redraw in a burst.
            phase = math.max(0, phase - math.floor((phase + 0.000000001) / interval) * interval)
        else
            phase = 0
        end
        started = true
        local step = pending
        pending = 0
        return step
    end
end
local function setWind(v)
    Config.GUST_ENABLED = v
    gustNextTimer, gustElapsed, gustIntensity = 0, 0, 0
    gustActive = false
    Config.sweep = nil
end
local function setLandings(v)
    landings = v
    if not v then
        for _, drop in ipairs(drops) do drop.SplashAge = -1 end
        for _, f in ipairs(s_flakes) do if f.Landed then f.LandTimer = 0 end end
    end
end
local function setFlash(v) Config.THUNDER_FLASH_ENABLED = v end

local settingsFile = "WeatherSettings_v1.txt"
local saved = {}
local fields = {}
local saveDelay
local disk = type(readfile) == "function" and type(writefile) == "function"
local function flushSettings()
    if not saveDelay then return end
    saveDelay = nil
    local rows = { "WeatherSettings:1" }
    for _, key in ipairs(fields) do
        rows[#rows + 1] = key .. "=" .. tostring(saved[key])
    end
    local data = table.concat(rows, "\n") .. "\n"
    _G.WeatherSettingsV1 = data
    if disk then
        local ok, result = pcall(writefile, settingsFile, data)
        if ok and result ~= false then
            _G.WeatherSettingsPending = nil
            return
        end
    end
    _G.WeatherSettingsPending = true
end
saveOnCleanup = flushSettings

local function readSettings()
    local data = _G.WeatherSettingsV1
    if disk and not _G.WeatherSettingsPending then
        local ok, text = pcall(readfile, settingsFile)
        if ok and type(text) == "string" then data = text end
    end
    local values = {}
    if type(data) == "string" and #data <= 4096 and data:match("^WeatherSettings:1[\r\n]") then
        for line in data:gmatch("[^\r\n]+") do
            local key, value = line:match("^([%w_]+)=([%w]+)$")
            if key then values[key] = value end
        end
    end
    return values
end
local loaded = readSettings()
if loaded.weather == "Petals" then loaded.weather = "Blossoms" end

local function bind(key, default, apply, options, lo, hi)
    fields[#fields + 1] = key
    local function normalize(v)
        if options then
            for i, name in ipairs(options) do
                if v == name or v == i - 1 then return name, i - 1 end
            end
        elseif lo then
            local n = tonumber(v)
            if n and n >= lo and n <= hi and n == math.floor(n) then return n end
        elseif v == true or v == "true" then return true
        elseif v == false or v == "false" then return false end
    end
    local function update(v, label, initial)
        local value, idx = normalize(v)
        if options and type(label) == "string" then
            local named, index = normalize(label)
            if named then value, idx = named, index end
        end
        if value == nil or value == saved[key] then return end
        saved[key] = value
        if options then apply(idx, value) else apply(value) end
        if not initial then
            saveDelay = 0.4
            if not lo then flushSettings() end
        end
    end
    local value = normalize(loaded[key])
    if value == nil then value = default end
    update(value, nil, true)
    return function(v, label) update(v, label, false) end
end
setEnabled = bind("enabled", true, setEnabled)
Config.options = {}
for i, name in ipairs(modes) do Config.options[i] = name end
Config.options[#modes + 1] = "None"
selectMode = bind("weather", loaded.weather and "None" or "Rain", selectMode, Config.options)
Config.setSmoothTransitions = bind("smoothTransitions", true, function(v)
    Config.smoothTransitions = v
    if not v and Config.transitionReady then Config.finishTransition() end
end)
Config.setTransitionDuration = bind("transitionMs", 900, function(v)
    Config.transitionDuration = v
end, nil, 300, 2500)
selectDensity = bind("amount", "Medium", selectDensity, levels)
setSize = bind("size", 110, setSize, nil, 65, 180)
setVisibility = bind("visibility", 85, setVisibility, nil, 20, 100)
setDistance = bind("distance", 500, setDistance, nil, 10, 1000)
selectQuality = bind("quality", "Balanced", selectQuality, qualities)
Config.setWeatherRate = bind("weatherHz", "Unlimited", Config.setWeatherRate, Config.weatherRates)
setWind = bind("wind", false, setWind)
setLandings = bind("landings", true, setLandings)
setFlash = bind("flash", false, setFlash)
Config.switch = {}
for _, name in ipairs(Config.layerNames) do
    Config.switch[name] = bind(name, false, function(v)
        Config[name] = v
        Config.resetLayer(name)
        Config.layerActive = Config.Butterflies or Config.Leaves or Config.Trails or Config.Twinkle
    end)
end
Config.lightStyles = { "Forked", "Single bolt", "Branching" }
Config.starStyles = { "Classic", "Long trails", "Meteor shower" }
Config.pickLight = bind("lightStyle", "Forked", function(_, v) Config.lightStyle = v end, Config.lightStyles)
Config.pickStar = bind("starStyle", "Classic", function(_, v) Config.starStyle = v end, Config.starStyles)
Config.rainSwitch = bind("thunderRain", true, function(v)
    Config.thunderRain = v
    if not v and Config.Mode == "Thunder" then clearDrops() end
end)
Config.setVeins = bind("veins", true, function(v) Config.veins = v end)
Config.setMarks = bind("markings", true, function(v) Config.markings = v end)
Config.toggleStars = bind("starfall", false, Config.switchStars)
Config.speedStars = bind("starSpeed", 100, function(v) Config.starSpeed = v / 100 end, nil, 25, 300)
Config.rateStars = bind("starInterval", 6, Config.setInterval, nil, 1, 60)
if loaded.lightningFade == "false" then loaded.lightningFadeMs = nil end
Config.setLightningFadeMs = bind("lightningFadeMs", 405, function(v) Config.LIGHTNING_FADE_MS = v end, nil, 1, 2000)
-- Each mode keeps its own color. Original palettes remain available for reset.
local colorModes = {
    Rain = { COL_RAIN, COL_SPLASH },
    Drizzle = { COL_RAIN, COL_SPLASH },
    Thunder = { COL_RAIN, COL_SPLASH },
    Snow = { COL_SNOW_CORE, COL_SNOW_ARM, COL_SNOW_LAND },
    Blizzard = { COL_SNOW_CORE, COL_SNOW_ARM, COL_SNOW_LAND },
    Blossoms = { rose, blush, pollen },
    Fireflies = { gold, honey, lime, COL_FIREFLY_CORE }
}
-- The first entry may be white, so choose a useful accent as the reference.
local colorBase = { Rain = COL_RAIN, Drizzle = COL_RAIN, Thunder = COL_RAIN,
    Snow = COL_SNOW_ARM, Blizzard = COL_SNOW_ARM, Blossoms = rose, Fireflies = gold }
Config.pickers = {}
for i, name in ipairs(modes) do Config.pickers[i] = name end
for _, name in ipairs(Config.layerNames) do
    Config.pickers[#Config.pickers + 1] = name
    colorBase[name] = Config.accents[name][1][1]
    colorModes[name] = {}
    for _, group in ipairs(Config.accents[name]) do
        for _, c in ipairs(group) do table.insert(colorModes[name], c) end
    end
end
local function toHex(c)
    return string.format("%02X%02X%02X", math.floor(c.R * 255 + 0.5),
        math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
end
local function fromHex(h)
    if type(h) ~= "string" or not h:match("^%x%x%x%x%x%x$") then return nil end
    return Color3.fromRGB(tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16))
end
local function shade(base, original, chosen)
    local d = (original.R + original.G + original.B - base.R - base.G - base.B) / 3
    local function channel(v)
        if d > 0 then return v + (1 - v) * math.min(0.85, d * 1.6) end
        return v * (1 + math.max(-0.8, d * 1.6))
    end
    return Color3.new(channel(chosen.R), channel(chosen.G), channel(chosen.B))
end
-- Preserve colors saved by the older preset menu.
local legacyBolt = { Ice = "64C8FF", Violet = "B473FF", Gold = "FFC355" }
fields[#fields + 1] = "lightningHex"
saved.lightningHex = legacyBolt[loaded.lightning] or
    (loaded.lightning ~= "Original" and fromHex(loaded.lightningHex) and loaded.lightningHex) or toHex(corona)
local rebuildMenu = false
local function refreshPalette()
    paletteMap = {}
    local mode = Config.Mode
    for _, name in ipairs(Config.pickers) do
        if name ~= "Butterflies" and (name == mode or Config.accents[name]) and saved["custom" .. name] then
            local chosen = fromHex(saved["color" .. name])
            if chosen then
                for _, original in ipairs(colorModes[name]) do
                    paletteMap[original] = shade(colorBase[name], original, chosen)
                end
            end
        end
    end
    local light = fromHex(saved.lightningHex) or corona
    Config.boltGlow = light
    Config.boltInner = light
    Config.boltCore = Color3.new(0.20 + light.R * 0.80, 0.20 + light.G * 0.80, 0.20 + light.B * 0.80)
    if saved.lightningHex == toHex(corona) then
        Config.boltInner, Config.boltCore = filament, COL_BOLT_CORE
    end
    for _, drop in ipairs(drops) do
        drop.Line.Color = paletteMap[COL_RAIN] or COL_RAIN
    end
end
local function saveColorSetting(key, value)
    if saved[key] == value then return end
    saved[key] = value
    saveDelay = 0.4
    refreshPalette()
end
local colorCallbacks = {}
local colorVersions = { boltVersion = 0, bolt = fromHex(saved.lightningHex) or corona }
Config.details = {
    { key = "veinColor", label = "Wing veins", flag = "veins", toggle = Config.setVeins },
    { key = "markColor", label = "Wing markings", flag = "markings", toggle = Config.setMarks }
}
for _, d in ipairs(Config.details) do
    local key = d.key
    d.default = Config[key]
    fields[#fields + 1] = key
    Config[key] = fromHex(loaded[key]) or d.default
    saved[key] = toHex(Config[key])
    d.pick = function(c)
        if c and c.R then Config[key] = c; saveColorSetting(key, toHex(c)) end
    end
end
Config.insects = {}
for i, original in ipairs(Config.accents.Butterflies) do
    local key = "butterfly" .. i
    local slot = { colors = original, swatch = original[1] }
    Config.insects[i] = slot
    slot.toggle = bind(key .. "On", true, function(v) slot.on = v end)
    fields[#fields + 1] = key
    local function tint(c)
        slot.swatch = c
        if toHex(c) == toHex(original[1]) then
            slot.colors = original
        else
            slot.colors = { c, Color3.new(c.R * 0.52, c.G * 0.48, c.B * 0.65),
                Color3.new(c.R * 0.57 + 0.43, c.G * 0.57 + 0.43, c.B * 0.57 + 0.43) }
        end
        return toHex(c)
    end
    local legacy = loaded.customButterflies == "true" and fromHex(loaded.colorButterflies)
    saved[key] = tint(fromHex(loaded[key]) or legacy or original[1])
    slot.pick = function(c)
        if c and c.R then
            local hex = tint(c)
            if hex ~= saved[key] then saved[key] = hex; saveDelay = 0.4 end
        end
    end
    slot.reset = function() slot.pick(original[1]) end
end
local colorWidgets = {}
local resettingColor = {}
for _, mode in ipairs(Config.pickers) do
    local customKey, colorKey = "custom" .. mode, "color" .. mode
    fields[#fields + 1] = customKey
    fields[#fields + 1] = colorKey
    saved[customKey] = loaded[customKey] == "true"
    local defaultHex = toHex(colorBase[mode])
    saved[colorKey] = saved[customKey] and fromHex(loaded[colorKey]) and loaded[colorKey] or defaultHex
    colorCallbacks[mode] = {
        swatch = fromHex(saved[colorKey]) or colorBase[mode],
        pick = function(c)
            if resettingColor[mode] then return end
            if c and c.R and c.G and c.B then
                colorCallbacks[mode].swatch = c
                local hex = toHex(c)
                saveColorSetting(colorKey, hex)
                saveColorSetting(customKey, hex ~= defaultHex)
            end
        end,
        reset = function()
            if mode == "Butterflies" then
                for _, d in ipairs(Config.details) do d.pick(d.default) end
                for _, slot in ipairs(Config.insects) do slot.reset() end
            end
            colorCallbacks[mode].swatch = colorBase[mode]
            saveColorSetting(customKey, false)
            saveColorSetting(colorKey, defaultHex)
            resettingColor[mode] = true
            local widget = colorWidgets[mode]
            local id = "wt_type_color_" .. mode .. "_" .. (colorVersions[mode] or 0)
            if widget then pcall(function() widget:SetValue(colorBase[mode]) end) end
            pcall(function() UI.SetValue(id, colorBase[mode]) end)
            resettingColor[mode] = nil
            colorVersions[mode] = (colorVersions[mode] or 0) + 1
            rebuildMenu = true
        end
    }
end
refreshPalette()
Config.refreshPalette = refreshPalette
Config.transitionReady = true
Config.finishTransition()
local function comboIndex(list, name)
    for i, v in ipairs(list) do if v == name then return i - 1 end end
    return 0
end

local syncingTypes = false
local function chooseWeather(index, mode, value)
    local previous = Config.requestedMode or Config.Mode
    if syncingTypes or (not value and mode ~= previous) then return end
    if value and mode == previous then return end
    syncingTypes = true
    if value then
        selectMode(index - 1, mode)
    else
        selectMode(#modes, "None")
    end
    refreshPalette()
    if previous ~= "None" and value then
        pcall(function() UI.SetValue("wt_type_" .. previous, false) end)
    end
    syncingTypes = false
    rebuildMenu = true
end
Config.toggleButterflies = function(v)
    if v ~= saved.Butterflies then
        Config.switch.Butterflies(v)
        rebuildMenu = true
    end
end
pcall(function() UI.RemoveTab("Weather") end)
Config.pages = { "Weather", "Nature", "Wind", "Sky" }
Config.layerLabels = { Butterflies = "Butterflies", Leaves = "Autumn Leaves", Trails = "Wind Trails", Twinkle = "Twinkling Stars" }
local function drawMenu(tab)
    rebuildMenu = false
    local selected = Config.requestedMode or Config.Mode
    local types = tab:Section("Weather Types V2", "Left", Config.pages)
    local page = types.page
    local all = type(page) ~= "number"
    local function row(mode, index, label)
        local cb = colorCallbacks[mode]
        local c = cb.swatch
        local version = colorVersions[mode] or 0
        if index then
            types:Toggle("wt_type_" .. mode, mode == "Thunder" and "Thunder  -  Lightning" or mode,
                selected == mode, function(v) chooseWeather(index, mode, v) end)
        else
            types:Toggle("wt_layer_" .. mode, label, saved[mode], mode == "Butterflies" and Config.toggleButterflies or Config.switch[mode])
        end
        if mode == "Thunder" then
            local bolt = colorVersions.bolt
            local suffix = "_" .. colorVersions.boltVersion
            types:ColorPicker("wt_lightning" .. suffix, bolt.R, bolt.G, bolt.B, 1, function(light)
                if not light or not light.R then return end
                colorVersions.bolt = light
                saveColorSetting("lightningHex", toHex(light))
            end)
            if selected ~= "Thunder" then return end
            types:Combo("wt_light_style", "Lightning style", Config.lightStyles,
                comboIndex(Config.lightStyles, saved.lightStyle), Config.pickLight)
            types:SliderInt("wt_storm_duration_v2" .. suffix, "Lightning fade time (Default is 405 ms)", 1, 2000,
                saved.lightningFadeMs, Config.setLightningFadeMs)
            types:Toggle("wt_storm_rain", "Thunder rain", saved.thunderRain, Config.rainSwitch)
        end
        local pickerId = "wt_type_color_" .. mode .. "_" .. version
        if mode == "Butterflies" then
            if not saved.Butterflies then return end
            for i, slot in ipairs(Config.insects) do
                local col = slot.swatch
                local id = "wt_butterfly_" .. i
                local extra = i == 4 and " (Heavy)" or i == 3 and " (Medium+)" or ""
                types:Toggle(id, "Butterfly " .. i .. extra, slot.on, slot.toggle)
                types:ColorPicker(id .. "_color_" .. version, col.R, col.G, col.B, 1, slot.pick)
            end
        else
            colorWidgets[mode] = types:ColorPicker(pickerId, c.R, c.G, c.B, 1, cb.pick)
        end
        if mode == "Thunder" then
            types:Toggle("wt_tfe", "Thunder screen flash", saved.flash, setFlash)
        elseif mode == "Butterflies" and saved.Butterflies then
            for _, d in ipairs(Config.details) do
                local color = Config[d.key]
                types:Toggle("wt_" .. d.flag, d.label, saved[d.flag], d.toggle)
                types:ColorPicker("wt_" .. d.key .. "_" .. version, color.R, color.G, color.B, 1, d.pick)
            end
        end
    end
    if all or page == 0 then
        for i = 1, 5 do row(modes[i], i) end
    end
    if all or page == 1 then
        for i = 6, 7 do row(modes[i], i) end
        row("Butterflies", nil, Config.layerLabels.Butterflies)
        row("Leaves", nil, Config.layerLabels.Leaves)
    end
    if all or page == 2 then
        types:Toggle("wt_wind", "Wind gusts", saved.wind, setWind)
        row("Trails", nil, Config.layerLabels.Trails)
    end
    if all or page == 3 then
        row("Twinkle", nil, Config.layerLabels.Twinkle)
        types:Toggle("wt_starfall", "Starfall", saved.starfall, function(v)
            if v == saved.starfall then return end
            Config.toggleStars(v)
            rebuildMenu = true
        end)
        if saved.starfall then
            types:Combo("wt_star_style", "Starfall style", Config.starStyles,
                comboIndex(Config.starStyles, saved.starStyle), Config.pickStar)
            types:SliderInt("wt_star_speed", "Star speed (%)", 25, 300, saved.starSpeed, Config.speedStars)
            types:SliderInt("wt_star_interval", "Average seconds between stars", 1, 60, saved.starInterval, Config.rateStars)
        end
    end
    local scene = tab:Section("Display", "Right")
    scene:Toggle("wt_en", "Enabled", saved.enabled, setEnabled)
    scene:Combo("wt_density", "Amount", levels, comboIndex(levels, saved.amount), selectDensity)
    scene:SliderInt("wt_size_pct", "Particle size (%)", 65, 180, saved.size, setSize)
    scene:SliderInt("wt_visibility_pct", "Visibility (%)", 20, 100, saved.visibility, setVisibility)
    scene:SliderInt("wt_distance", "Render distance (studs)", 10, 1000, saved.distance, setDistance)
    scene:Combo("wt_quality", "Quality", qualities, comboIndex(qualities, saved.quality), selectQuality)
    scene:Combo("wt_hz", "Weather updates (Hz)", Config.weatherRates, comboIndex(Config.weatherRates, saved.weatherHz), Config.setWeatherRate)
    scene:Toggle("wt_land", "Landing effects", saved.landings, setLandings)
    scene:Toggle("wt_smooth_transitions", "Smooth weather transitions", saved.smoothTransitions, Config.setSmoothTransitions)
    scene:SliderInt("wt_transition_ms", "Transition duration (ms)", 300, 2500, saved.transitionMs, Config.setTransitionDuration)
    local reset
    if selected ~= "None" then
        reset = tab:Section("Colors", "Left")
        if selected == "Thunder" then
            reset:Button("Reset rain color", colorCallbacks.Thunder.reset)
            reset:Button("Reset lightning color and fade", function()
                colorVersions.bolt = corona
                colorVersions.boltVersion = colorVersions.boltVersion + 1
                saveColorSetting("lightningHex", toHex(corona))
                Config.setLightningFadeMs(405)
                flushSettings()
                rebuildMenu = true
            end)
        else
            reset:Button("Reset " .. selected .. " color", colorCallbacks[selected].reset)
        end
    end
    for _, name in ipairs(Config.layerNames) do
        if saved["custom" .. name] or (name == "Butterflies" and saved.Butterflies) then
            reset = reset or tab:Section("Colors", "Left")
            reset:Button("Reset " .. Config.layerLabels[name] .. " color", colorCallbacks[name].reset)
        end
    end
end
pcall(function() UI.AddTab("Weather", drawMenu) end)

nextBoltTimer = randf(Config.THUNDER_BOLT_MIN_INTERVAL, Config.THUNDER_BOLT_MAX_INTERVAL)
gustNextTimer = 0

cleanupConnection = RunService.RenderStepped:Connect(function(dt)
    if Config.stopped then return end
    if rebuildMenu then
        if rebuildMenu == true then
            rebuildMenu = 0.08
        else
            rebuildMenu = rebuildMenu - (dt or 0.016)
        end
    end
    if rebuildMenu and rebuildMenu <= 0 then
        rebuildMenu = false
        pcall(function()
            UI.RemoveTab("Weather")
            UI.AddTab("Weather", drawMenu)
        end)
    end
    if saveDelay then
        saveDelay = saveDelay - (dt or 0.016)
        if saveDelay <= 0 then flushSettings() end
    end
    if not Config.Enabled and hidden then
        Config.resetWeatherClock()
        return
    end
    local idle = Config.Mode == "None" and not Config.stars and not Config.layerActive and not Config.GUST_ENABLED
    local idleChanged = Config.weatherIdle ~= idle
    if Config.Enabled and idle and not idleChanged then
        Config.resetWeatherClock()
        return
    end

    local clampedDt
    if Config.Enabled then
        clampedDt = Config.nextWeatherStep(dt, hidden or idleChanged)
        if not clampedDt and not idle then return end
    end
    Config.weatherIdle = idle
    local camera = Config.Enabled and Workspace.CurrentCamera
    if not Config.Enabled or not camera then
        Config.resetWeatherClock()
        if hidden then return end
        hidden = true
    else
        hidden = false
    end

    local prevLines = activeLines
    local prevCircles = activeCircles
    local prevTris = activeTris
    activeLines = 0
    activeCircles = 0
    activeTris = 0

    if hidden then
        Config.finishTransition()
        for _, d in ipairs(drops) do
            if d.Showing then d.Line.Visible = false end
            d.Showing = false
        end
        if flashSquare then flashSquare.Visible = false end
        flashAge = -1
        hideUnused(prevLines, prevCircles, prevTris)
        return
    end

    if idle then
        Config.resetWeatherClock()
        if flashSquare then flashSquare.Visible = false end
        flashAge = -1
        hideUnused(prevLines, prevCircles, prevTris)
        return
    end
    local cf = camera.CFrame
    local fovOK, fov = pcall(readFov, camera)
    Config.frameCF, Config.frameViewport, Config.frameFov = cf, camera.ViewportSize, fovOK and fov or nil
    local camPos = cf.Position
    elapsed = elapsed + clampedDt
    frameCamera = camPos
    local look = cf.LookVector
    forwardX, forwardZ = nil, nil
    updateBounds(camera)
    viewX = nil
    if look then
        viewX, viewY, viewZ = look.X, look.Y, look.Z
        local len = math.sqrt(look.X ^ 2 + look.Z ^ 2)
        if len > 0.2 then forwardX, forwardZ = look.X / len, look.Z / len end
    end

    prepareProjection(camera)
    local character = player.Character
    recycleBudget = math.max(2, math.ceil((quality == 'Low' and 10 or 18) * math.min(1, clampedDt * 60)))
    frameCenter = getPlayerPos(character) or camPos
    Config.updateAvatarOcclusion(character, camera, cf, look)
    Config.stepTransition(clampedDt)

    if Config.GUST_ENABLED or Config.Leaves or Config.Trails or (Config.Mode ~= "Fireflies" and Config.Mode ~= "None") then
        updateGust(clampedDt)
    end

    if Config.Mode ~= "Thunder" and (#activeBolts > 0 or flashAge >= 0) then
        if #activeBolts > 0 then activeBolts = {} end
        if flashSquare then flashSquare.Visible = false end
        flashAge = -1
    end

    if Config.layerActive or gustActive then Config.layers(clampedDt) end
    local view = Config.stars and Config.frameViewport
    if Config.stars and view then Config.starfall(clampedDt, view) end
    if Config.Mode == "None" then
        hideUnused(prevLines, prevCircles, prevTris)
        return
    end
    Config.weatherPaintAlpha = Config.transitionAlpha or 1
    if snowy() then
        if #drops > 0 then clearDrops() end
        if #fireflies > 0 then clearFireflies() end
        ensureFlakesCount(Config.SNOW_COUNT)
        tickSnow(clampedDt, camPos, camera)
    elseif Config.Mode == "Fireflies" then
        if #drops > 0 then clearDrops() end
        if #s_flakes > 0 then clearFlakes() end
        ensureFirefliesCount(Config.FIREFLY_COUNT)
        tickFireflies(clampedDt, camPos, camera)
    else
        if #s_flakes > 0 then clearFlakes() end
        if #fireflies > 0 then clearFireflies() end
        local rainCount = Config.RAIN_COUNT
        if Config.Mode == "Thunder" then
            rainCount = math.floor(rainCount * Config.THUNDER_COUNT_MULT)
        end

        if Config.GUST_AFFECTS_COUNT and gustIntensity > 0 then
            local effCountMul = 1.0 + (gustCountMul - 1.0) * gustIntensity
            rainCount = math.floor(rainCount * effCountMul)
        end
        if Config.Mode == "Thunder" then
            tickThunder(clampedDt, camPos, camera, rainCount)
        else
            tickRain(clampedDt, camPos, camera, rainCount)
        end
    end

    if Config.Mode ~= "Thunder" or Config.thunderRain then distantWeather(camera, camPos, clampedDt) end
    Config.weatherPaintAlpha = 1
    hideUnused(prevLines, prevCircles, prevTris)
end)
