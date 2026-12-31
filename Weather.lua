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
    if Config.crystalsActive then Config.endCrystals() end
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
    if Config.clearCrystals then Config.clearCrystals() end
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

-- Some builds report a local camera child even with its owning root
-- excluded from RaycastParams. Validate ownership before peeling it.
function Config.belongsToWeatherForeground(part,root)
    return part:IsDescendantOf(root)
end
local function isHitVisible(hit)
    if not hit or not hit.Instance then return true end
    local inst=hit.Instance
    if inst:IsA("Terrain") then return true end
    if inst:IsA("BasePart") then
        if Config.weatherNearForeground and frameCamera and hit.Position then
            local p=hit.Position
            local dx,dy,dz=p.X-Config.cameraX,p.Y-Config.cameraY,p.Z-Config.cameraZ
            if dx*dx+dy*dy+dz*dz<=18*18 then
                for _,root in ipairs(Config.weatherIgnoreRoots or {}) do
                    local ok,owned=pcall(Config.belongsToWeatherForeground,inst,root)
                    if ok and owned==true then
                        Config.foregroundHits=(Config.foregroundHits or 0)+1
                        return false,true
                    end
                end
            end
        end
        return inst.Transparency<1
    end
    return true
end

local function raycastVisible(origin, direction, params, skyProbe)
    local hit = Workspace:Raycast(origin, direction, params)
    if not hit then return end
    local visible,localForeground=isHitVisible(hit)
    if visible then return hit end
    local finish = origin + direction
    local step = direction.Unit * 0.05
    local start, activeParams = origin, params
    local exclusions,tried
    local remaining=skyProbe and 2 or 15
    local foregroundRemaining=8
    while remaining>0 or (localForeground and foregroundRemaining>0) do
        if localForeground and foregroundRemaining>0 then foregroundRemaining=foregroundRemaining-1
        else remaining=remaining-1 end
        if (finish-hit.Position).Magnitude<=0.06 then return nil end
        local inst=hit.Instance
        local peeled=false
        if inst then
            local already=false
            if tried then
                for _,v in ipairs(tried) do if v==inst then already=true;break end end
            end
            if not already then
                tried=tried or {}
                tried[#tried+1]=inst
                -- A fully transparent leaf can be excluded from this single
                -- weather ray. Never exclude a parent containing geometry.
                local canPeel=localForeground
                if not canPeel then
                    local ok,children=pcall(function() return inst:GetChildren() end)
                    canPeel=ok and type(children)=="table" and #children==0
                end
                if canPeel then
                    local prepared, temporary=pcall(function()
                        if not Config.weatherPeelParams then
                            local rp=RaycastParams.new()
                            rp.FilterType=Enum.RaycastFilterType.Exclude
                            rp.IgnoreWater=true
                            Config.weatherPeelParams=rp
                        end
                        if not exclusions then
                            exclusions={}
                            for _,v in ipairs(Config.weatherIgnoreRoots or {}) do exclusions[#exclusions+1]=v end
                        end
                        exclusions[#exclusions+1]=inst
                        Config.weatherPeelParams.FilterDescendantsInstances=exclusions
                        return Config.weatherPeelParams
                    end)
                    if prepared and temporary then
                        local queried,result=pcall(function()
                            return Workspace:Raycast(start,finish-start,temporary)
                        end)
                        if queried then
                            hit=result
                            activeParams=temporary
                            peeled=true
                            if not hit then return end
                            visible,localForeground=isHitVisible(hit)
                            if visible then return hit end
                        else
                            activeParams,exclusions=params,nil
                        end
                    else
                        activeParams,exclusions=params,nil
                    end
                end
            end
        end
        if not peeled then
            start=hit.Position+step
            hit=Workspace:Raycast(start,finish-start,activeParams)
            if not hit then return end
            visible,localForeground=isHitVisible(hit)
            if visible then return hit end
        end
    end
    if skyProbe then return true end -- Unresolved transparent stack: retain sky occlusion.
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
    local basisRevision = 0
    local cameraNear,nearSupported=0.1,nil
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
        if changed then basisRevision = basisRevision + 1 end
        basisCamera, basisValid = camera, true
        fx, fy, fz, rx, ry, rz, ux, uy, uz = lx, ly, lz, arx, ary, arz, aux, auy, auz
        halfW, halfH, scale = hw, hh, k
        return true, changed
    end

    function Config.depthDelta(x, y, z)
        if basisValid then return x*fx + y*fy + z*fz end
    end

    function Config.depthAt(p)
        return Config.depthDelta(p.X-Config.cameraX, p.Y-Config.cameraY, p.Z-Config.cameraZ)
    end

    local cameraPartCount = 0
    local function scan(character, camera)
        local n = 0
        local function collect(owner, cameraPart, limit)
            if not owner then return end
            local ok, all = pcall(function() return owner:GetDescendants() end)
            if not ok or type(all) ~= "table" then return end
            local count = 0
            for _, part in ipairs(all) do
                if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" then
                    n = n + 1
                    count = count + 1
                    local e = parts[n]
                    if not e then e = {pose={}, mask={edges={}}}; parts[n] = e end
                    if e.part~=part or e.cameraPart~=cameraPart then
                        e.visible=false
                        e.cameraModifierSupported=nil
                    end
                    e.part,e.cameraPart=part,cameraPart
                    if count >= limit then break end
                end
            end
        end
        -- Own camera children get a projection mask, never a world ray hit.
        -- Keep separate caps so a viewmodel cannot exhaust the avatar budget.
        collect(camera, true, 48)
        cameraPartCount = n
        collect(character, false, 64)
        for i=n+1,partCount do parts[i].part=nil; parts[i].visible=false end
        partCount = n
    end

    -- GetComponents yields nine scalars in one native call. Verify the
    -- layout against the vector properties before using it; older VMs
    -- retain the original accessor path.
    local matrixAxes,matrixNonSymmetric
    local function readMatrix(cf) return cf:GetComponents() end
    local function readAxes(cf) return cf.RightVector,cf.UpVector,cf.LookVector end
    local function readPivot(part) return part:GetPivot() end
    local function readModifier(part) return part.LocalTransparencyModifier end
    local function findHead(character) return character:FindFirstChild("Head") end
    local function readPosition(part) return part.Position end
    local function axesOf(cf,legacy)
        if not legacy and matrixAxes~=false then
            local ok,_,_,_,a,b,c,d,e,f,g,h,i=pcall(readMatrix,cf)
            if ok and type(a)=="number" and type(b)=="number" and type(c)=="number" and
               type(d)=="number" and type(e)=="number" and type(f)=="number" and
               type(g)=="number" and type(h)=="number" and type(i)=="number" then
                local nonSymmetric=b~=d or c~=g or f~=h
                if matrixAxes and (matrixNonSymmetric or not nonSymmetric) then return a,d,g,b,e,h,-c,-f,-i end
                local good,right,up,look=pcall(readAxes,cf)
                if good and right and up and look then
                    local ax,ay,az,bx,by,bz,cx,cy,cz=right.X,right.Y,right.Z,up.X,up.Y,up.Z,look.X,look.Y,look.Z
                    matrixAxes=ax==a and ay==d and az==g and bx==b and by==e and bz==h and cx==-c and cy==-f and cz==-i
                    if matrixAxes and nonSymmetric then matrixNonSymmetric=true end
                    return ax,ay,az,bx,by,bz,cx,cy,cz
                end
            end
            matrixAxes=false
        end
        local ok,right,up,look=pcall(readAxes,cf)
        if ok and right and up and look then
            return right.X,right.Y,right.Z,up.X,up.Y,up.Z,look.X,look.Y,look.Z
        end
    end

    local function capture(e, x, y, z)
        local part = e.part
        if part.Transparency >= 0.98 then return false end
        local pos=part.Position
        if not pos then return false end
        -- Camera children outside the immediate view cannot be viewmodels.
        -- Restrict this mask to foreground parts; never collect world objects.
        if e.cameraPart then
            local dx,dy,dz=pos.X-Config.cameraX,pos.Y-Config.cameraY,pos.Z-Config.cameraZ
            if dx*dx+dy*dy+dz*dz>18*18 then return false end
        end
        if e.cameraPart then
            if e.cameraModifierSupported~=false then
                local ok,modifier=pcall(readModifier,part)
                e.cameraModifierSupported=ok and type(modifier)=="number"
                if e.cameraModifierSupported and modifier>=0.98 then return false end
            end
        elseif localTransparencySupported~=false then
            local ok,modifier=pcall(readModifier,part)
            localTransparencySupported=ok and type(modifier)=="number"
            if localTransparencySupported and modifier>=0.98 then return false end
        end
        local size=part.Size
        if not size then return false end
        local ok, pivot = pcall(readPivot,part)
        local arx,ary,arz,brx,bry,brz,crx,cry,crz
        if ok and pivot then
            -- Use the direct orientation accessors for foreground meshes.
            arx,ary,arz,brx,bry,brz,crx,cry,crz=axesOf(pivot,e.cameraPart)
        end
        local ax, ay, az = size.X*0.5, size.Y*0.5, size.Z*0.5
        local axx, axy, axz, bxx, bxy, bxz, cxx, cxy, cxz
        local cameraFallback=e.cameraPart and not arx
        if arx then
            axx, axy, axz = arx*ax, ary*ax, arz*ax
            bxx, bxy, bxz = brx*ay, bry*ay, brz*ay
            cxx, cxy, cxz = crx*az, cry*az, crz*az
        elseif cameraFallback then
            -- An unreported viewmodel orientation cannot justify inflating a
            -- thin mesh to a sphere. Use its actual extents in camera space.
            axx,axy,axz,bxx,bxy,bxz,cxx,cxy,cxz=ax,0,0,0,ay,0,0,0,az
        else
            local radius = sqrt(ax*ax+ay*ay+az*az)
            axx, axy, axz, bxx, bxy, bxz, cxx, cxy, cxz = radius,0,0,0,radius,0,0,0,radius
        end
        local px, py, pz = pos.X-x, pos.Y-y, pos.Z-z
        if e.cameraPart then
            if not basisValid then return false end
            local dx,dy,dz=pos.X-Config.cameraX,pos.Y-Config.cameraY,pos.Z-Config.cameraZ
            -- Store camera-mounted geometry directly in camera coordinates.
            -- Moving the camera alone does not change their screen silhouettes.
            px,py,pz=dx*rx+dy*ry+dz*rz,dx*ux+dy*uy+dz*uz,dx*fx+dy*fy+dz*fz
            if not cameraFallback then
                axx,axy,axz=axx*rx+axy*ry+axz*rz,axx*ux+axy*uy+axz*uz,axx*fx+axy*fy+axz*fz
                bxx,bxy,bxz=bxx*rx+bxy*ry+bxz*rz,bxx*ux+bxy*uy+bxz*uz,bxx*fx+bxy*fy+bxz*fz
                cxx,cxy,cxz=cxx*rx+cxy*ry+cxz*rz,cxx*ux+cxy*uy+cxz*uz,cxx*fx+cxy*fy+cxz*fz
            end
        end
        if e.visible and e.px==px and e.py==py and e.pz==pz and
            e.axx==axx and e.axy==axy and e.axz==axz and e.bxx==bxx and e.bxy==bxy and e.bxz==bxz and
            e.cxx==cxx and e.cxy==cxy and e.cxz==cxz then return true, false end
        e.poseRevision=(e.poseRevision or 0)+1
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

    local function sampleHead(character,x,y,z)
        if not character then headX=nil; return end
        local ok,head=pcall(findHead,character)
        if ok and head then
            local good,pos=pcall(readPosition,head)
            if good and pos then headX,headY,headZ=pos.X-x,pos.Y-y,pos.Z-z
            else headX=nil end
        else headX=nil end
    end
    local function sampleParts(x,y,z,firstPerson,bodyOnly)
        local changed=false
        local first=bodyOnly and cameraPartCount+1 or 1
        local last=firstPerson and cameraPartCount or partCount
        for i=first,last do
            local e=parts[i]
            local prev=e.visible
            local ok,visible,moved=pcall(capture,e,x,y,z)
            e.visible=ok and visible
            if not not prev~=not not e.visible or moved then changed=true end
        end
        return changed
    end

    local function projectBox(e,x,y,z,forcedNear)
        local clipNear=forcedNear or (e.cameraPart and cameraNear or 0.06)
        local pose = e.pose
        if e.cameraPart then x,y,z=0,0,0 end
        local near, far = huge, -huge
        pointCount = 0
        for i=1,24,3 do
            local dx,dy,dz = x+pose[i],y+pose[i+1],z+pose[i+2]
            local a,b,d
            if e.cameraPart then a,b,d=dx,dy,dz
            else a,b,d=dx*rx+dy*ry+dz*rz,dx*ux+dy*uy+dz*uz,dx*fx+dy*fy+dz*fz end
            near,far = min(near,d),max(far,d)
            corners[i],corners[i+1],corners[i+2] = a,b,d
            if d >= clipNear then addPoint(a,b,d) end
        end
        if far <= clipNear then return end

        -- A camera inside a local body/accessory box must not turn its
        -- near-plane-clipped silhouette into a full-screen weather mask.
        if near < clipNear then
            local dx,dy,dz=x+e.px,y+e.py,z+e.pz
            local a=e.axx*e.axx+e.axy*e.axy+e.axz*e.axz
            local b=e.bxx*e.bxx+e.bxy*e.bxy+e.bxz*e.bxz
            local c=e.cxx*e.cxx+e.cxy*e.cxy+e.cxz*e.cxz
            if a>0 and b>0 and c>0 and
                abs(dx*e.axx+dy*e.axy+dz*e.axz)<a and
                abs(dx*e.bxx+dy*e.bxy+dz*e.bxz)<b and
                abs(dx*e.cxx+dy*e.cxy+dz*e.cxz)<c then
                return
            end
        end

        -- Only boxes that actually straddle the near plane require edge clipping.
        if near < clipNear then
            for i=0,7 do
                local n=i*3+1
                local d=corners[n+2]
                for _,step in ipairs(cornerEdges) do
                    if math.floor(i/step)%2==0 then
                        local j=(i+step)*3+1
                        local q=corners[j+2]
                        if (d>=clipNear)~=(q>=clipNear) then
                            local t=(clipNear-d)/(q-d)
                            addPoint(corners[n]+(corners[j]-corners[n])*t,
                                corners[n+1]+(corners[j+1]-corners[n+1])*t,clipNear)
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
        -- If the build doesn't expose its near plane, a tiny foreground
        -- box between the eye and .5 studs can accidentally fill the
        -- whole overlay. Only reclip an implausibly large near-plane
        -- mask; ordinary guns and known camera planes are unaffected.
        if e.cameraPart and nearSupported~=true and not forcedNear and near<0.1 then
            local w=max(0,min(halfW*2,right)-max(0,left))
            local h=max(0,min(halfH*2,bottom)-max(0,top))
            if w*h>3.2*halfW*halfH then return projectBox(e,x,y,z,0.5) end
        end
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
        m.cameraPart=e.cameraPart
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
        m.left,m.top,m.right,m.bottom,m.near=left,top,right,bottom,max(clipNear,near)
        m.pointX,m.pointY=hullScratch[1][1],hullScratch[1][2]
        return m
    end

    local function rebuild(x,y,z,firstPerson)
        maskCount=0
        unionLeft,unionTop,unionRight,unionBottom,unionNear=huge,huge,-huge,-huge,huge
        for i=1,partCount do
            local e=parts[i]
            if e.visible and (e.cameraPart or not firstPerson) then
                local m
                if e.cameraPart then
                    if e.maskRevision~=e.poseRevision or e.maskW~=halfW or e.maskH~=halfH or e.maskScale~=scale or e.maskNear~=cameraNear or e.maskNearSupported~=nearSupported then
                        e.cachedCameraMask=projectBox(e,x,y,z)
                        e.maskRevision,e.maskW,e.maskH,e.maskScale,e.maskNear,e.maskNearSupported=e.poseRevision,halfW,halfH,scale,cameraNear,nearSupported
                    end
                    m=e.cachedCameraMask
                else
                    -- One moving limb must not force every stationary hull to be sorted again.
                    -- The projection depends only on the pose, relative origin and camera basis.
                    if e.bodyPose~=e.poseRevision or e.bodyBasis~=basisRevision or
                       e.bodyX~=x or e.bodyY~=y or e.bodyZ~=z then
                        e.bodyMask=projectBox(e,x,y,z)
                        e.bodyPose,e.bodyBasis=e.poseRevision,basisRevision
                        e.bodyX,e.bodyY,e.bodyZ=x,y,z
                    end
                    m=e.bodyMask
                end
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
    local rayCamera
    local function readNearPlane(camera) return camera.NearPlaneZ end
    Config.occlusionEpoch=0
    function Config.updateAvatarOcclusion(character,camera,cf,look)
        Config.drawDepth=nil
        local dirty=false
        local characterChanged=character~=lastCharacter
        local cameraChanged=camera~=rayCamera
        if characterChanged or cameraChanged then
            -- Camera children are viewmodels, not world roofs or wall surfaces.
            -- Rebuild only when either owning root changes, not every frame.
            local ignored={}
            if character then ignored[#ignored+1]=character end
            if camera then ignored[#ignored+1]=camera end
            groundParams.FilterDescendantsInstances=ignored
            occlusionParams.FilterDescendantsInstances=ignored
            Config.weatherIgnoreRoots=ignored
            Config.foregroundHits=0
            rayCamera=camera
        end
        if cameraChanged then cameraNear,nearSupported=0.1,nil end
        if characterChanged or cameraChanged then
            lastCharacter=character
            nextParts,nextPose=0,0
            sampleX=nil
            partCount,maskCount=0,0
            headX=nil
            wasFirstPerson=false
            dirty=true
        end
        local x,y,z=Config.centerX,Config.centerY,Config.centerZ
        local sampleDue=elapsed+0.000001>=nextPose
        if sampleX then
            local dx,dy,dz=x-sampleX,y-sampleY,z-sampleZ
            if dx*dx+dy*dy+dz*dz>0.45*0.45 then sampleDue=true end
        end
        if (character or camera) and elapsed+0.000001>=nextParts then
            scan(character,camera)
            nextParts=elapsed+0.35
            sampleDue=true
            dirty=true
        end
        -- Roblox clips foreground geometry at .1-.5 studs. Use the exact
        -- plane when exposed; otherwise use the minimum documented plane.
        if sampleDue and cameraPartCount>0 and nearSupported~=false then
            local ok,value=pcall(readNearPlane,camera)
            local newSupport=ok and type(value)=="number" and value<=-0.09999 and value>=-0.50001
            local newNear=newSupport and -value or 0.1
            if newNear~=cameraNear or newSupport~=nearSupported then dirty=true end
            cameraNear,nearSupported=newNear,newSupport
        end
        cf=cf or camera.CFrame
        look=look or cf.LookVector
        -- Capture camera-relative poses using the current frame, not its predecessor.
        if sampleDue or not basisValid or camera~=basisCamera or not look or
            look.X~=fx or look.Y~=fy or look.Z~=fz then
            local ok, changed=cameraBasis(camera,cf,look)
            basisValid=ok
            if changed then dirty=true end
        end
        local camX,camY,camZ=Config.cameraX,Config.cameraY,Config.cameraZ
        if sampleDue then sampleHead(character,x,y,z) end
        local firstPerson=false
        if headX then
            local dx,dy,dz=x+headX-camX,y+headY-camY,z+headZ-camZ
            local distance2=dx*dx+dy*dy+dz*dz
            firstPerson=distance2<0.75*0.75 or (cameraPartCount>0 and distance2<1.4*1.4)
        end
        Config.weatherNearForeground=firstPerson or cameraPartCount>0
        -- Body hulls are not used in first person. Keep the camera
        -- viewmodel poses fresh and capture the body immediately on exit.
        if (character or camera) and sampleDue then
            if sampleParts(x,y,z,firstPerson,false) then dirty=true end
            sampleX,sampleY,sampleZ=x,y,z
            if nextPose>elapsed or nextPose==0 then nextPose=elapsed+1/144
            else nextPose=nextPose+max(1,math.floor((elapsed-nextPose)*144)+1)/144 end
        elseif wasFirstPerson and not firstPerson then
            if sampleParts(x,y,z,false,true) then dirty=true end
        elseif not character and not camera and sampleDue then
            nextPose=elapsed+1/144
        end
        -- Smooth camera travel already gets refreshed by particle-local timers.
        -- Only a camera replacement or a large single-frame teleport invalidates
        -- every ray cache at once; ordinary motion must not force a ray storm.
        local invalidate=characterChanged or cameraChanged or not cx
        if not invalidate then
            local dx,dy,dz=camX-cx,camY-cy,camZ-cz
            invalidate=dx*dx+dy*dy+dz*dz>=16*16
        end
        if invalidate then Config.occlusionEpoch=Config.occlusionEpoch+1 end
        if rootX~=x or rootY~=y or rootZ~=z or cx~=camX or cy~=camY or cz~=camZ then dirty=true end
        rootX,rootY,rootZ,cx,cy,cz=x,y,z,camX,camY,camZ
        if firstPerson~=wasFirstPerson then dirty=true end
        wasFirstPerson=firstPerson
        if not basisValid then
            maskCount=0
        elseif dirty then
            rebuild(x-cx,y-cy,z-cz,firstPerson)
        end
    end

    -- Explicit, read-only check for testing whether this game's geometry is
    -- reported to Matcha's weather rays. Do not expose object names or positions.
    function Config.occlusionInfo()
        local result="unavailable"
        if frameCamera and basisValid then
            local ok,hit=pcall(raycastVisible,frameCamera,Vector3.new(fx,fy,fz)*60,occlusionParams)
            if ok then result=hit and "hit" or "miss" end
        end
        local viewmodels,largest=0,0
        if basisValid and halfW>0 and halfH>0 then
            for i=1,maskCount do
                local m=masks[i]
                if m.cameraPart then
                    viewmodels=viewmodels+1
                    local w=max(0,min(halfW*2,m.right)-max(0,m.left))
                    local h=max(0,min(halfH*2,m.bottom)-max(0,m.top))
                    largest=max(largest,w*h/(4*halfW*halfH))
                end
            end
        end
        print("[Weather] camera parts="..cameraPartCount..", active masks="..maskCount..", center world ray="..result)
        print(string.format("[Weather] viewmodel masks=%d, largest bounds=%.1f%%, near plane=%.2f, local foreground hits skipped=%d",viewmodels,largest*100,cameraNear,Config.foregroundHits or 0))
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
            local margin=m.cameraPart and max(0.5,width*0.5+0.25) or pad
            if depth>m.near+0.06 and not disjoint(left,top,right,bottom,m,margin) then
                local lo,hi=interval(m,x1,y1,x2,y2,margin)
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
            local margin=m.cameraPart and radius+0.25 or pad
            if d>m.near+0.06 and not disjoint(x,y,x,y,m,margin) then
                local inside=true
                local e=m.edges
                for j=1,m.count,3 do
                    if e[j]*x+e[j+1]*y+e[j+2]+margin<0 then inside=false;break end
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
            local margin=m.cameraPart and 0.25 or pad
            if d>m.near+0.06 and not disjoint(left,top,right,bottom,m,margin) then
                if interval(m,ax,ay,bx,by,margin) or interval(m,bx,by,tx,ty,margin) or interval(m,tx,ty,ax,ay,margin) then return true end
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

-- Keep the seventh point at 2*pi rather than snapping it to the first.
Config.hexCos,Config.hexSin={},{}
for i=0,6 do
    local angle=i*math.pi/3
    Config.hexCos[i],Config.hexSin[i]=math.cos(angle),math.sin(angle)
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
    local x,y=sc.X,sc.Y
    local prev=Vector2.new(x+Config.hexCos[0]*w,y+Config.hexSin[0]*h)
    for i=1,6 do
        local nextPoint=Vector2.new(x+Config.hexCos[i]*w,y+Config.hexSin[i]*h)
        stroke(prev,nextPoint,tint,1,0.72*(1-a))
        prev=nextPoint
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

-- Snow and blizzard use one tinted cutout sprite per visible crystal. Six
-- PNGs cover a full turn by sixfold symmetry; each pooled image keeps
-- its texture for life, even as flakes spin or are recycled.
do
    local textures = {
        "\137\080\078\071\013\010\026\010\000\000\000\013\073\072\068\082\000\000\000\064\000\000\000\064\008\004\000\000\000\000\096\185\085\000\000\010\143\073\068\065\084\120\218\197\153\123\112\085\213\021\198\191\115\206\013\036\033\040\096\120\040\169\004\016\068\065\106\017\106\117\180\086\165\034\042\058\074\029\011\005\199\103\181\029\167\116\024\045\042\029\173\024\173\078\045\022\237\180\021\170\128\128\012\034\015\165\136\081\172\128\192\136\132\135\098\021\008\079\065\032\036\144\196\132\144\220\243\248\245\143\172\156\220\144\135\134\202\116\223\153\204\189\217\103\175\189\206\090\223\090\235\219\107\059\232\255\059\220\147\090\229\041\033\087\210\005\090\169\183\116\166\028\185\074\200\059\041\089\156\236\199\195\101\061\000\051\113\241\078\086\078\235\045\224\072\186\069\247\043\084\164\010\133\010\117\092\145\018\026\175\203\108\246\148\090\192\069\244\005\224\125\046\098\030\000\143\243\067\086\003\021\100\225\224\180\078\098\235\021\240\232\200\007\084\002\053\084\001\080\074\013\112\156\089\036\240\078\173\002\078\108\133\124\002\082\071\192\116\068\090\202\083\167\000\003\142\080\103\229\042\146\148\043\233\057\021\075\146\246\107\154\060\157\038\201\087\095\101\136\086\033\161\021\198\119\232\207\062\042\184\159\094\004\108\069\204\005\224\081\068\146\125\116\224\097\146\108\160\115\107\144\144\104\197\251\071\202\081\142\164\191\107\191\060\189\045\041\067\146\148\041\105\165\174\210\006\245\146\052\072\029\084\044\087\252\047\137\200\137\141\232\041\097\223\067\185\202\215\109\218\041\041\071\145\134\168\159\042\036\073\149\058\095\093\037\245\146\180\077\087\171\080\174\034\147\083\159\158\156\102\028\211\044\212\156\102\102\078\227\113\202\001\248\154\003\000\020\114\012\128\018\038\146\213\194\202\038\103\154\246\076\027\028\132\131\199\239\153\066\187\216\167\117\002\122\241\009\013\071\200\251\228\054\218\172\027\255\228\014\139\155\054\077\227\226\196\244\154\192\161\039\133\172\165\011\030\195\001\248\045\034\129\075\002\209\131\110\008\177\139\050\086\017\017\001\240\049\017\075\017\034\151\206\246\180\135\152\006\064\063\018\244\161\144\181\116\192\033\209\048\109\055\054\147\199\040\032\164\011\226\054\002\124\238\136\035\124\048\229\020\115\047\067\128\127\035\242\001\152\138\199\033\170\057\157\209\084\242\037\093\076\142\152\143\207\081\186\033\110\004\034\122\219\230\078\211\081\128\174\087\145\010\084\163\072\085\122\076\011\212\078\158\164\010\073\190\134\105\180\114\117\154\164\169\042\150\180\192\102\164\131\010\245\166\126\169\053\234\047\169\157\166\170\076\147\245\153\164\064\009\213\040\075\055\235\110\069\042\209\001\133\186\082\104\133\156\056\074\098\227\139\073\064\013\035\025\211\032\195\193\040\060\058\112\024\072\242\046\197\246\255\165\156\205\108\000\038\144\205\059\150\025\191\102\185\057\197\033\193\124\160\138\208\100\149\209\131\009\000\140\181\029\083\092\224\032\246\016\226\003\021\064\005\183\242\052\059\008\128\017\008\241\025\062\155\017\221\153\102\034\143\114\016\128\002\246\218\022\111\208\147\222\004\248\188\140\016\179\001\159\205\060\072\030\224\083\001\084\001\203\026\043\224\033\238\037\004\066\032\162\130\092\196\077\064\200\135\140\160\051\235\129\002\092\132\184\132\021\156\056\054\050\012\033\006\001\240\008\103\113\059\187\128\082\050\016\183\155\053\067\160\156\161\056\038\073\013\033\216\151\151\136\072\146\036\164\156\007\226\101\000\199\129\205\086\015\133\024\203\046\176\056\056\196\111\072\067\164\225\242\125\032\178\076\001\112\152\158\060\199\113\124\146\004\212\048\145\179\083\097\216\048\012\219\051\197\002\011\243\104\000\252\129\071\089\197\049\083\192\177\186\032\058\177\134\136\136\119\232\030\115\036\153\002\101\228\243\000\239\002\095\083\012\177\212\099\220\213\116\030\112\072\240\016\135\128\128\181\140\099\167\153\043\000\110\071\136\013\192\134\020\221\051\016\175\002\048\030\145\105\138\213\042\000\147\016\098\145\073\001\088\205\067\236\039\004\054\048\250\068\023\184\136\243\044\163\193\002\068\130\071\168\034\032\137\079\021\127\163\011\235\082\020\168\115\067\062\017\240\034\066\036\076\104\173\002\015\209\131\133\036\241\241\009\056\192\047\016\109\216\108\202\068\180\175\123\149\122\011\100\048\131\183\025\202\026\096\014\003\152\077\050\126\028\014\081\002\108\196\197\179\205\175\224\003\002\034\034\124\094\103\000\066\164\225\113\033\000\159\114\052\197\240\069\220\067\087\010\128\185\092\203\042\158\192\109\012\194\250\207\114\032\009\004\148\050\153\149\041\152\216\098\079\228\050\237\004\070\084\065\030\157\016\162\095\202\198\176\152\124\124\083\002\254\210\114\045\168\229\115\099\216\070\141\045\223\070\058\226\054\182\019\224\147\196\231\013\046\098\002\071\013\223\095\090\053\172\004\096\055\099\185\156\085\132\248\248\132\172\100\056\098\032\021\038\045\201\060\206\079\113\096\035\005\092\050\140\227\064\033\099\153\006\020\144\197\213\108\049\119\212\191\089\025\179\233\097\032\124\152\001\228\091\073\174\207\160\001\211\105\079\087\014\000\147\152\108\107\171\120\218\162\165\145\002\245\064\060\070\030\237\017\226\121\136\179\220\110\150\152\010\073\066\102\032\196\130\024\241\233\172\032\192\039\002\130\216\109\069\108\005\126\141\016\063\178\228\021\212\003\176\177\005\060\158\228\067\006\217\239\238\060\111\254\171\102\010\217\136\107\041\033\034\036\073\200\122\046\103\014\000\143\049\130\029\132\248\132\068\108\101\048\098\024\005\166\068\057\215\147\101\018\239\098\013\119\219\203\126\035\033\185\135\050\019\177\140\031\196\233\122\067\003\067\215\062\113\036\254\237\003\179\173\120\187\060\096\181\002\246\242\211\134\134\111\094\001\023\199\066\100\143\097\225\103\049\064\029\060\054\002\075\121\134\168\001\034\106\051\252\195\108\002\230\165\132\106\023\094\180\039\222\070\118\108\241\190\013\037\243\016\099\168\226\057\075\049\110\092\045\010\128\057\136\062\252\139\200\066\049\032\224\031\100\219\236\220\184\210\213\254\061\143\229\084\114\089\067\195\183\116\048\113\036\033\041\071\142\006\234\074\073\129\220\006\140\054\148\116\174\178\027\016\239\028\157\099\051\141\071\027\185\058\211\036\059\223\196\138\157\184\168\236\052\227\189\074\239\184\212\212\186\096\021\011\105\106\204\224\115\096\030\094\019\046\120\203\092\208\200\014\141\141\146\105\124\248\026\214\083\077\008\148\049\145\076\155\221\148\178\097\073\156\136\142\167\036\237\058\023\212\129\048\002\214\050\192\094\043\171\037\016\058\100\048\151\125\140\055\010\042\070\198\245\096\027\035\105\207\056\042\009\009\240\041\077\073\068\019\024\192\050\142\225\019\016\242\021\163\240\184\038\014\195\227\220\018\239\048\142\175\120\170\190\014\052\151\136\234\216\077\026\139\129\249\022\015\176\207\222\039\032\096\102\019\137\200\143\227\226\211\152\140\172\003\254\212\128\069\133\045\037\162\052\158\136\163\122\054\203\129\215\017\105\044\032\192\055\118\080\108\098\062\078\073\068\055\178\195\084\043\143\121\068\192\002\218\227\178\017\152\195\011\166\220\215\220\093\207\005\026\083\178\090\224\044\140\043\221\046\218\113\006\127\228\000\062\001\001\062\207\146\205\205\108\177\240\043\109\144\136\086\112\041\223\227\101\227\000\001\133\140\035\141\206\028\142\211\212\098\206\105\025\003\233\136\078\172\035\100\051\016\018\240\009\187\083\096\119\212\208\157\193\131\102\137\186\177\147\177\038\037\097\181\178\118\108\138\093\179\015\120\003\033\218\053\086\192\193\161\003\171\249\156\113\236\001\158\065\140\166\060\037\215\173\162\000\040\033\027\135\068\204\009\170\008\137\040\037\143\142\022\059\046\217\028\001\190\224\063\241\218\136\082\238\035\147\133\192\071\252\138\047\153\067\162\206\226\245\000\236\019\047\152\099\252\184\138\000\159\128\131\140\067\076\007\014\219\070\117\074\044\006\224\233\056\239\057\136\142\028\006\166\147\198\083\148\153\059\202\121\146\142\040\038\243\149\245\007\222\084\004\140\224\125\032\228\043\102\198\036\194\007\126\135\072\099\009\080\108\010\008\151\182\136\089\198\255\068\134\157\167\235\020\088\132\016\019\077\066\109\012\077\165\136\000\088\206\037\245\152\059\049\013\221\023\047\000\088\079\053\176\148\215\040\050\012\116\068\118\078\022\055\178\135\176\001\045\175\085\224\040\016\176\151\151\088\002\036\217\149\034\049\105\197\173\201\040\112\185\137\124\035\095\033\095\112\029\189\227\003\120\033\251\129\035\116\052\024\014\096\126\003\202\090\123\048\073\224\210\137\035\064\017\251\109\054\162\063\119\114\208\024\118\200\171\092\209\084\030\240\016\079\166\192\006\122\034\126\002\068\044\229\124\196\043\192\097\058\032\058\145\103\029\194\166\142\102\167\083\004\204\192\227\098\086\018\001\023\035\250\155\212\168\229\195\105\109\050\217\010\192\020\022\081\141\015\076\064\164\179\025\159\067\156\193\232\056\048\223\098\221\009\135\211\249\156\203\089\028\193\231\061\132\152\000\248\148\050\139\201\064\196\078\195\068\011\135\211\125\012\078\033\214\133\212\000\147\112\201\098\055\144\100\071\108\163\039\144\101\194\212\227\121\053\219\141\069\009\143\073\064\210\120\081\068\068\063\070\112\140\010\134\214\087\197\068\074\141\159\166\085\042\213\097\013\084\040\105\146\102\041\221\218\012\145\042\117\189\070\232\034\221\042\169\084\031\107\152\142\075\074\147\036\165\171\068\037\242\180\069\023\168\173\250\232\005\237\215\044\121\010\085\035\201\211\117\170\209\104\077\144\171\116\045\209\000\069\218\043\199\250\104\058\177\017\045\092\235\012\157\131\024\074\068\064\094\220\162\233\197\054\062\034\151\028\096\045\125\217\066\004\188\066\022\229\148\147\201\040\010\089\109\153\046\129\120\001\031\024\130\184\028\128\129\102\248\102\073\169\139\139\067\087\242\153\073\022\046\087\000\112\167\225\059\013\209\198\068\124\070\146\138\216\085\219\172\108\137\182\056\136\052\227\126\127\006\170\232\129\071\119\242\153\073\122\204\056\191\085\179\218\065\220\202\253\041\141\087\215\190\141\100\079\124\234\173\059\136\188\099\109\058\047\165\077\151\206\120\126\220\114\251\186\233\141\221\166\009\036\066\092\192\155\182\233\014\139\151\189\166\204\017\030\164\077\051\047\210\172\204\111\190\152\073\164\056\040\193\068\059\130\133\044\226\116\075\197\143\114\041\219\077\137\077\140\073\169\247\141\186\130\173\111\215\135\010\236\091\066\145\110\080\158\050\037\125\034\087\069\042\087\166\036\169\173\214\170\088\210\081\073\023\106\150\206\083\100\114\081\208\012\083\062\137\091\179\080\142\010\180\090\059\244\115\093\165\164\134\075\106\035\025\109\191\068\133\026\162\169\058\160\121\218\151\210\005\252\206\239\140\028\243\242\038\034\150\027\213\040\102\009\240\154\117\153\090\041\049\209\202\027\051\148\148\163\051\228\043\212\213\246\223\108\221\160\064\213\202\084\082\021\241\193\230\148\221\154\185\116\051\158\188\157\067\086\233\107\219\049\171\105\027\007\234\041\187\055\068\145\210\149\035\233\089\013\210\123\146\164\191\106\176\022\201\081\142\060\113\234\111\078\029\196\133\092\137\016\235\240\241\153\133\016\195\201\109\237\141\089\235\049\080\171\177\163\205\146\210\020\168\076\009\073\037\114\229\105\153\205\182\246\034\246\164\110\207\093\057\138\132\186\042\079\101\122\076\213\146\092\017\087\184\083\174\192\119\056\254\011\165\211\106\212\193\241\252\042\000\000\000\000\073\069\078\068\174\066\096\130",
        "\137\080\078\071\013\010\026\010\000\000\000\013\073\072\068\082\000\000\000\064\000\000\000\064\008\004\000\000\000\000\096\185\085\000\000\010\105\073\068\065\084\120\218\189\217\123\184\093\243\153\007\240\119\237\189\079\194\017\183\049\145\152\025\151\166\068\092\070\024\074\031\207\012\170\153\018\170\117\105\235\169\073\233\140\041\134\233\204\184\022\051\046\197\060\237\180\110\085\119\051\034\232\160\084\081\060\212\227\022\183\048\050\162\148\084\042\017\142\068\036\008\039\206\101\239\189\214\103\254\216\191\179\236\115\114\232\073\210\206\111\061\207\057\251\172\179\246\239\189\172\247\253\190\223\247\253\101\226\247\178\042\081\148\063\087\105\101\107\164\064\022\089\100\145\071\022\098\207\136\120\052\178\088\213\013\173\249\085\085\049\013\252\109\250\107\021\190\093\089\035\235\199\198\189\241\131\200\163\136\099\066\136\253\163\022\017\069\100\127\120\015\084\140\022\014\004\183\219\204\002\112\136\080\051\105\085\118\090\061\241\153\016\106\214\049\093\019\239\106\042\048\205\183\060\161\225\116\161\250\135\083\032\019\118\178\151\016\246\083\024\088\185\102\250\244\227\223\143\002\085\181\100\107\168\180\125\010\059\235\195\063\010\191\198\245\150\144\020\105\232\050\205\090\058\070\026\138\171\226\242\001\181\194\094\201\210\059\049\087\184\014\185\121\142\215\099\206\170\249\115\056\097\213\100\239\030\078\208\153\196\079\146\149\138\100\194\193\022\131\194\209\194\211\224\044\225\183\186\085\109\233\100\091\039\111\173\166\007\106\214\181\004\199\171\008\103\041\220\172\086\110\216\033\108\225\089\228\030\183\131\069\224\175\133\023\213\221\163\027\011\117\202\006\249\110\004\010\100\066\213\151\077\020\118\082\104\248\146\208\233\077\044\049\070\168\180\001\077\167\159\042\176\066\031\154\078\112\173\030\141\244\122\102\025\253\187\197\015\085\160\162\230\022\116\059\216\151\209\052\199\246\198\090\161\048\067\168\165\231\062\103\039\033\028\052\040\007\006\086\221\067\142\179\193\144\216\025\129\002\153\176\094\202\104\230\151\027\062\171\142\019\133\048\193\001\014\069\191\093\132\023\113\141\183\219\114\224\029\167\153\108\101\179\042\035\245\064\230\088\117\069\218\240\014\059\184\074\093\019\083\084\141\245\102\169\086\151\139\240\146\112\043\154\022\186\076\097\086\219\094\195\035\104\246\201\065\088\017\038\089\046\215\167\048\199\122\194\205\232\177\169\048\005\077\079\187\032\041\081\152\042\188\012\190\045\228\230\009\091\058\205\095\202\212\210\126\219\153\110\202\112\194\135\207\130\189\093\097\069\114\040\175\219\213\211\104\120\200\238\254\073\129\175\009\135\122\015\077\087\024\231\125\176\155\240\138\062\119\089\142\030\235\011\021\021\225\113\044\053\070\038\076\180\206\224\216\104\143\128\204\134\030\078\182\125\232\165\020\088\253\122\203\016\235\086\200\077\082\021\038\251\013\120\085\029\043\028\226\098\239\149\096\220\112\151\035\132\176\174\197\026\158\208\033\236\167\233\177\193\217\049\216\249\091\129\062\092\040\156\137\102\018\126\134\253\204\084\199\018\235\037\036\216\200\061\109\145\063\176\150\185\193\215\221\007\038\009\219\107\224\108\161\226\191\241\170\117\212\062\002\249\161\089\112\136\035\237\163\238\045\019\132\147\052\053\212\083\018\134\215\240\084\137\023\161\226\034\061\101\002\246\122\192\081\198\011\225\049\077\111\024\043\115\032\114\191\241\107\111\232\085\184\122\036\072\120\032\158\115\147\174\180\121\003\247\217\197\007\184\190\172\116\153\138\240\080\202\129\179\108\095\086\139\013\045\198\173\066\056\029\077\117\175\122\083\003\199\024\227\044\215\026\215\050\100\229\010\024\166\184\084\095\233\210\110\093\073\133\247\244\226\095\019\032\085\146\027\091\145\240\247\101\198\087\133\109\053\021\022\248\133\185\222\067\175\109\133\009\233\110\023\248\101\235\181\175\012\025\231\151\162\011\052\028\096\093\119\036\021\114\124\094\197\232\050\203\247\213\167\192\100\029\070\165\042\018\190\148\162\135\069\122\240\162\176\179\025\138\054\188\028\070\129\022\018\182\194\233\005\223\243\025\039\226\081\033\252\023\234\026\056\041\061\061\193\041\158\033\137\058\169\204\243\154\112\042\248\027\157\106\186\048\223\204\004\215\185\092\191\071\092\109\124\171\084\173\012\067\083\076\183\079\201\103\174\196\012\055\089\152\138\076\003\231\059\204\125\009\043\148\042\092\162\042\084\085\085\204\192\114\029\058\029\043\111\171\023\045\191\206\055\122\100\132\100\099\095\112\093\089\221\232\214\093\162\126\107\061\226\229\182\059\191\176\126\242\192\083\232\114\181\197\104\200\021\122\205\115\169\061\093\047\215\048\219\230\003\112\052\060\017\235\144\217\210\194\054\081\079\057\213\102\038\153\045\215\080\215\112\131\109\132\007\080\248\145\091\193\115\038\010\187\122\111\037\171\091\105\029\078\074\119\094\179\101\043\139\062\142\142\132\131\211\163\175\250\190\221\202\255\124\022\185\134\220\075\118\020\222\002\007\011\151\232\197\091\030\150\107\106\042\212\117\123\196\009\102\106\202\189\108\170\159\097\169\025\096\191\086\206\013\095\173\050\153\117\189\238\113\123\025\147\002\180\166\035\117\064\141\228\246\186\115\125\136\166\079\233\180\191\183\074\032\110\097\099\175\175\009\225\011\109\056\121\139\173\132\175\058\106\160\052\013\071\062\091\037\100\186\134\199\108\034\172\149\146\174\038\156\131\046\231\012\114\240\010\215\154\159\146\052\151\091\236\066\247\160\238\053\251\056\001\204\065\067\175\163\218\104\205\176\080\188\185\177\194\168\132\112\044\179\103\249\149\170\112\019\230\009\251\122\077\179\045\064\007\222\117\097\137\241\066\197\143\203\187\047\153\042\115\082\242\219\116\235\232\248\072\137\193\041\184\167\015\116\217\067\024\101\099\055\104\162\223\097\066\085\038\083\241\012\110\019\214\243\131\054\026\086\215\109\150\163\204\198\035\194\040\021\225\068\052\052\092\148\036\028\146\240\245\192\118\047\012\014\188\083\210\118\135\165\123\183\036\033\167\165\232\232\176\008\143\184\198\007\037\214\181\058\162\111\138\004\203\211\101\170\050\085\225\043\073\228\207\141\215\033\236\102\158\199\109\220\206\150\063\114\127\077\077\167\203\082\131\117\170\113\206\087\232\073\001\116\101\202\140\161\176\210\130\161\220\050\007\248\099\189\248\078\105\095\077\216\221\082\240\019\097\180\048\234\147\041\089\038\252\155\092\142\119\241\130\207\216\197\092\117\204\052\051\193\074\174\174\207\109\254\093\094\178\071\184\094\031\190\146\068\183\242\038\108\224\087\222\119\120\106\120\134\246\089\049\192\133\198\185\198\017\194\055\044\072\148\132\183\109\042\140\118\174\102\091\034\181\200\250\102\101\115\062\207\145\154\041\192\010\185\063\087\209\081\066\249\100\167\091\236\201\146\164\102\195\121\160\038\156\129\062\179\208\244\015\038\123\070\083\097\182\235\189\157\222\118\083\110\190\075\116\161\207\012\021\231\037\056\014\147\188\044\087\087\248\208\022\105\235\063\117\156\135\203\048\157\252\113\060\121\000\124\182\051\015\244\251\108\042\179\031\182\149\206\022\248\060\107\109\225\083\158\005\119\123\080\129\011\140\115\184\167\213\021\026\248\149\093\125\209\237\222\105\195\137\155\172\157\122\237\202\240\172\056\019\054\241\168\186\166\155\125\219\211\250\213\147\213\253\238\119\154\021\184\074\088\091\232\116\071\027\099\152\151\224\120\248\085\119\172\077\071\218\025\109\229\131\149\138\200\082\019\133\237\192\241\178\178\199\057\095\049\008\120\159\247\093\059\056\047\249\170\169\223\195\254\197\085\184\032\237\062\209\185\158\048\117\232\171\024\128\160\125\061\099\137\166\060\225\219\002\151\090\140\071\253\145\029\093\009\246\077\104\216\202\241\179\146\176\069\174\176\087\185\233\185\009\124\114\255\145\200\041\039\059\210\131\122\083\105\091\073\129\076\024\147\154\139\150\213\013\223\212\097\180\158\054\127\020\026\182\076\095\206\172\165\230\112\020\022\216\168\004\178\081\042\190\147\160\171\129\123\077\112\206\032\159\046\178\223\208\056\024\152\120\061\137\194\047\189\136\165\054\178\190\099\144\123\222\045\206\182\016\111\232\148\169\150\009\118\045\248\169\048\090\181\036\234\183\226\029\243\147\010\237\201\187\204\215\141\031\090\138\006\112\032\108\228\084\159\023\046\027\066\180\246\022\194\075\120\044\137\009\027\154\230\030\253\026\152\094\086\207\086\142\207\198\243\054\113\127\073\099\235\030\116\138\231\053\236\051\146\001\197\255\200\045\118\143\027\205\065\191\109\084\237\161\174\233\071\194\104\083\092\151\230\033\045\021\027\046\087\075\197\042\108\104\041\102\010\225\231\010\253\154\122\029\033\076\244\142\186\195\092\233\240\193\081\240\145\232\081\042\038\130\227\132\112\007\094\051\166\028\073\221\230\135\094\040\069\047\109\067\137\007\140\079\072\191\099\034\222\115\253\157\187\219\006\023\231\026\235\129\242\249\117\219\225\120\112\115\186\129\039\205\179\185\170\077\189\163\225\137\164\237\065\110\108\131\164\185\014\245\085\185\194\050\143\131\005\254\066\168\056\024\205\004\105\176\196\178\244\042\007\056\244\098\103\014\158\038\175\060\035\027\037\100\182\208\143\239\039\162\029\062\173\007\079\185\016\247\010\199\131\255\053\218\127\106\160\219\052\225\098\133\194\110\182\117\167\038\046\183\181\005\037\137\091\096\154\113\191\123\072\053\080\048\254\202\009\214\078\247\106\194\142\014\080\081\085\055\055\049\005\110\018\126\216\198\247\150\163\105\051\097\015\112\158\176\150\087\021\250\228\222\180\221\240\089\048\088\133\108\229\146\217\054\120\237\176\204\251\030\078\057\112\166\245\052\117\059\058\077\013\151\224\102\085\021\039\039\215\223\230\160\244\074\090\120\112\116\130\177\017\052\038\237\131\218\214\239\077\124\195\157\250\083\248\181\248\223\147\184\066\216\195\135\022\218\202\182\041\041\111\196\114\063\041\189\051\048\248\152\063\028\020\143\100\080\187\187\027\146\149\173\064\044\218\202\205\167\069\073\103\007\102\173\207\201\205\021\182\241\164\092\195\102\014\180\084\238\091\067\199\216\035\019\191\069\219\232\229\117\071\058\030\133\101\222\064\195\237\214\047\137\109\203\254\109\192\253\042\194\025\114\075\172\047\140\179\245\234\012\171\051\153\241\222\196\108\151\226\102\225\187\201\173\127\098\150\188\108\201\170\165\026\107\187\069\151\189\101\042\046\196\029\105\168\019\031\199\007\070\226\131\253\101\054\198\157\194\189\224\114\145\218\044\150\154\054\100\251\129\049\247\040\095\180\081\050\164\178\166\227\250\138\110\139\076\215\171\129\083\108\160\097\153\139\147\018\091\181\169\144\141\108\086\062\242\019\147\170\154\137\046\215\061\168\007\154\157\114\224\159\053\204\178\193\032\202\153\181\133\100\182\230\010\084\132\057\165\187\063\090\189\254\044\013\032\059\071\054\156\094\147\099\187\187\162\043\046\138\157\227\236\136\040\098\121\204\141\136\074\124\047\214\138\090\188\018\061\171\113\104\185\202\199\118\173\086\253\034\133\194\221\058\253\012\108\035\218\064\107\021\175\218\042\029\085\174\136\142\200\099\106\100\017\241\219\232\137\067\226\204\104\198\043\145\069\115\181\015\064\087\241\192\174\042\028\173\240\134\073\042\035\061\154\251\164\107\245\014\175\039\198\187\177\044\178\016\213\136\200\215\232\252\219\255\227\081\253\112\235\255\000\202\194\200\100\104\113\078\152\000\000\000\000\073\069\078\068\174\066\096\130",
        "\137\080\078\071\013\010\026\010\000\000\000\013\073\072\068\082\000\000\000\064\000\000\000\064\008\004\000\000\000\000\096\185\085\000\000\010\136\073\068\065\084\120\218\189\217\123\148\085\245\117\007\240\125\206\189\051\060\196\068\124\027\223\143\130\239\106\173\049\054\218\016\173\245\017\141\068\099\150\044\147\026\027\163\171\245\153\168\169\141\086\147\054\118\185\192\213\172\096\052\070\173\084\077\020\053\070\163\069\124\046\053\168\024\240\137\098\020\004\001\021\065\016\112\024\096\230\222\115\206\167\127\204\153\203\029\102\006\070\150\245\119\255\185\235\158\115\127\123\255\246\227\187\191\123\255\018\241\169\175\036\034\006\188\109\250\169\009\173\150\123\165\033\068\242\089\043\032\178\040\034\137\136\034\054\249\172\045\144\068\196\150\113\113\140\012\145\198\177\049\043\158\137\109\035\025\160\021\108\248\147\072\251\125\086\081\085\021\110\199\123\182\023\102\128\159\008\173\146\013\239\158\110\224\100\093\058\022\141\239\201\058\111\228\145\069\030\017\079\196\138\216\062\038\198\062\177\099\136\060\254\020\105\212\006\228\136\126\079\157\008\169\068\216\196\136\198\175\209\100\141\068\056\220\015\013\210\034\060\047\199\026\005\158\023\194\008\067\203\183\214\243\089\223\195\077\133\138\022\079\203\157\034\084\202\223\214\138\223\069\013\215\011\223\214\189\114\133\087\140\051\089\167\231\012\218\056\005\082\067\077\180\216\063\011\095\007\103\168\072\092\099\177\163\074\043\036\018\219\250\064\134\171\044\086\119\184\059\021\114\107\215\060\067\075\091\126\034\005\170\194\201\160\176\183\219\020\218\029\045\028\007\238\042\223\232\178\200\151\117\200\080\184\064\248\033\234\106\222\081\247\174\083\237\188\113\046\072\037\070\090\163\080\104\179\186\084\229\084\019\021\024\045\180\168\072\164\090\132\049\168\107\051\066\152\085\090\107\184\220\180\038\087\125\066\005\186\254\242\013\171\101\160\195\120\203\144\225\093\067\123\036\101\034\252\139\012\047\025\013\062\018\118\196\111\132\029\054\108\131\190\127\030\106\119\095\245\178\186\014\133\057\194\158\166\203\240\043\033\236\098\180\207\187\197\035\182\080\049\196\071\165\207\235\152\096\011\167\098\150\187\045\182\194\168\030\153\179\065\005\082\097\148\185\086\053\002\169\046\247\051\225\015\200\125\081\197\150\222\195\034\112\167\112\029\086\163\064\110\190\229\052\133\226\143\026\049\051\032\005\170\194\143\074\175\103\038\120\169\052\253\101\086\160\238\066\225\024\212\077\055\013\220\143\057\014\244\226\058\025\176\210\076\147\140\181\201\250\243\160\047\000\026\226\066\039\154\129\237\108\101\113\121\158\162\220\248\122\119\203\113\140\029\044\149\163\205\023\133\187\081\055\207\227\106\230\057\204\078\090\007\000\243\235\001\162\125\100\110\018\014\180\066\046\067\205\201\038\151\106\044\049\092\248\059\157\234\218\028\108\144\118\020\118\181\141\194\003\141\074\081\105\156\062\237\219\014\253\137\111\177\185\231\116\186\222\227\086\168\171\041\044\018\082\019\228\184\081\024\044\124\183\004\156\235\192\084\225\112\140\023\190\108\084\137\021\209\008\195\100\032\010\164\042\126\234\117\031\089\163\121\213\241\144\240\059\020\014\043\097\058\092\217\244\252\114\007\025\175\240\186\023\213\113\076\025\085\137\176\179\173\250\082\161\175\044\216\171\073\236\114\212\252\192\109\165\136\187\045\199\159\027\166\173\010\019\080\067\102\133\158\235\014\251\011\085\137\067\173\242\158\061\036\037\132\173\199\002\137\033\038\090\224\191\156\233\111\236\096\010\078\016\030\047\085\200\241\211\070\106\037\042\090\077\085\148\160\005\171\188\105\146\113\238\193\026\007\074\133\007\193\009\027\182\192\090\040\234\254\118\136\220\012\021\035\045\084\168\041\172\177\171\138\022\085\213\178\044\189\012\158\114\141\051\029\110\135\210\243\063\107\064\247\206\086\042\204\082\017\118\055\197\191\075\187\173\208\031\027\008\045\194\086\190\228\012\109\010\051\188\111\181\092\038\247\177\189\155\222\109\117\002\088\100\080\015\166\052\204\060\188\169\085\056\007\185\155\013\179\153\059\209\102\211\238\120\232\159\106\037\070\152\175\247\202\240\134\067\028\235\007\198\123\196\219\086\171\225\090\097\176\138\138\084\085\226\107\200\141\053\072\234\233\006\138\172\082\151\251\111\085\213\046\059\245\149\003\221\193\245\247\229\159\218\189\229\127\093\235\092\163\092\220\003\102\187\087\033\243\142\157\026\233\086\041\129\169\011\017\231\202\021\222\053\222\031\204\151\203\236\223\095\012\036\061\136\215\169\086\154\226\104\059\244\192\242\095\160\174\144\153\099\170\219\076\110\064\240\171\054\149\150\192\187\141\054\204\115\159\023\180\171\227\028\033\220\137\143\156\110\172\233\206\018\210\117\197\031\232\171\229\249\071\129\113\013\203\084\085\013\146\250\014\058\213\113\133\040\249\112\102\046\120\080\168\026\172\226\159\192\169\066\120\006\053\231\185\216\109\058\026\206\128\145\205\022\072\037\014\210\137\175\011\169\191\210\001\078\043\003\178\251\157\233\141\088\040\028\237\243\229\091\123\184\021\252\162\124\115\170\066\187\209\206\114\163\162\169\076\053\187\239\125\219\074\214\158\190\085\082\158\122\177\157\202\004\092\128\213\254\178\244\106\042\236\045\195\195\222\065\097\169\027\193\019\066\120\068\142\127\053\218\053\178\038\097\245\094\049\179\212\173\174\048\162\047\023\156\175\019\047\027\034\132\043\101\114\179\109\041\145\170\010\087\129\003\252\181\246\018\122\234\010\255\225\104\023\154\212\004\071\089\047\161\011\221\235\106\231\249\016\111\172\149\216\045\120\184\227\203\080\187\087\013\191\115\090\009\047\093\039\076\181\072\165\102\082\178\189\031\151\100\133\162\113\198\162\073\116\174\048\207\227\110\112\153\015\049\215\048\225\115\166\150\044\162\235\064\209\141\255\143\226\014\223\242\076\015\173\159\118\138\155\192\207\133\240\053\020\094\117\143\183\045\237\017\078\154\084\120\221\004\055\032\247\084\089\089\031\085\096\154\095\054\089\231\138\046\199\118\103\237\216\198\022\175\058\195\159\144\149\001\053\220\027\114\076\242\162\118\069\159\098\115\047\185\223\101\102\043\044\183\133\016\110\000\183\026\215\068\239\088\096\156\125\077\148\249\241\090\005\018\045\082\015\032\115\139\016\118\179\004\075\253\214\115\022\088\217\036\182\104\112\163\053\037\021\045\100\114\167\009\155\089\129\219\133\193\090\084\077\041\255\179\200\175\028\224\126\212\202\180\078\237\217\027\136\062\103\009\062\116\157\071\205\236\161\117\079\209\153\204\213\142\176\163\219\027\017\158\235\116\128\243\192\241\018\021\169\176\181\121\050\029\078\041\027\189\215\202\006\038\041\075\088\169\064\042\156\238\094\175\244\074\151\238\083\183\201\021\022\058\201\094\037\020\063\032\012\178\020\153\011\074\101\023\152\165\048\191\209\013\086\132\131\117\098\161\081\082\097\247\210\102\035\036\107\177\053\132\175\244\033\180\067\142\037\078\119\176\111\042\026\097\024\101\032\141\055\006\204\020\078\080\107\196\254\248\038\166\208\042\124\175\012\187\157\165\194\024\153\231\109\214\204\147\123\042\144\043\188\237\028\071\184\068\046\247\107\033\220\140\220\065\042\090\085\036\030\046\139\076\055\194\015\051\065\161\083\038\183\143\138\065\170\077\196\099\162\194\124\219\074\084\250\106\217\187\092\240\093\191\113\178\147\212\021\046\041\209\160\203\026\203\188\174\093\225\133\198\196\032\053\220\107\013\184\121\218\116\075\203\254\177\174\048\182\177\245\032\187\057\210\149\022\154\111\143\050\217\251\160\166\205\072\216\021\068\031\155\235\049\157\104\243\144\215\180\201\113\065\143\158\120\015\011\228\061\112\125\077\163\055\250\137\243\221\236\041\179\203\042\081\022\157\082\120\047\114\222\221\015\181\024\230\085\117\203\204\052\167\196\241\171\133\048\073\161\221\246\018\149\114\034\212\034\060\139\194\044\015\026\231\031\029\105\023\123\120\171\023\004\023\114\203\076\052\084\218\212\033\244\161\192\090\046\124\150\016\254\008\014\081\177\159\078\220\183\142\225\014\045\163\096\171\030\155\029\042\147\171\171\251\192\211\030\198\219\014\180\077\233\184\126\184\087\053\034\034\138\072\098\086\092\022\219\196\109\145\196\062\113\072\020\241\090\188\020\121\124\051\090\035\226\150\136\024\026\091\199\110\049\050\246\138\061\099\223\200\162\026\119\196\146\104\141\034\034\068\026\121\108\031\149\200\066\084\099\121\028\023\029\049\063\118\138\085\177\056\034\138\136\216\051\222\010\145\244\026\092\245\226\130\225\223\192\037\066\226\111\173\208\225\033\143\152\221\163\081\201\020\030\046\007\021\221\054\124\172\124\086\195\227\194\217\152\228\112\103\187\214\019\106\238\042\089\116\191\180\188\162\042\149\216\199\108\083\109\094\034\214\246\030\105\074\211\220\066\011\020\101\005\252\117\083\231\179\147\014\204\240\203\082\133\123\220\185\078\221\104\055\172\119\167\220\183\103\214\142\024\171\194\183\213\204\117\187\153\024\099\211\070\151\084\224\082\161\069\085\184\004\156\047\076\094\135\132\212\045\242\130\187\028\209\215\168\162\255\017\077\210\212\172\141\180\133\048\069\225\115\134\088\137\204\247\045\082\096\140\080\085\241\010\010\215\171\216\090\167\092\077\221\028\215\184\008\019\250\159\023\173\111\076\185\110\222\206\183\074\171\051\193\203\194\081\058\213\116\250\138\240\165\210\065\060\102\044\037\015\092\100\055\225\247\106\070\110\204\160\114\045\166\237\238\072\023\233\208\110\142\154\090\025\162\151\150\185\190\196\118\174\082\040\092\236\234\038\074\150\225\003\155\059\002\207\186\194\207\109\050\240\222\176\219\248\251\123\210\108\237\235\208\143\194\020\167\224\029\215\163\048\211\010\228\182\019\046\149\097\186\239\151\145\240\103\047\053\254\057\186\247\188\104\125\010\084\203\154\208\181\058\045\051\205\172\038\114\210\233\068\225\001\240\060\238\080\081\041\001\253\114\097\156\188\012\198\076\135\055\220\103\155\129\102\193\090\011\028\101\190\039\093\238\061\107\236\034\188\136\154\149\040\204\016\090\108\229\102\167\009\251\149\155\191\008\094\176\175\193\086\201\117\200\252\222\023\250\155\024\109\056\002\186\026\245\215\117\008\007\128\015\236\235\013\133\220\197\189\020\222\079\093\174\013\109\158\108\196\067\135\019\133\150\129\103\065\207\077\067\162\221\002\187\251\173\002\119\008\071\168\171\225\036\081\178\132\046\154\125\141\028\231\058\206\026\020\022\120\095\046\183\220\182\125\143\235\054\124\091\146\056\193\056\171\202\232\207\112\088\057\182\036\211\233\224\166\082\027\094\193\199\118\020\198\168\227\123\070\246\042\201\159\064\129\084\248\139\117\202\107\238\086\023\097\146\115\081\152\111\072\131\172\132\099\077\115\180\080\113\019\058\236\044\156\109\186\051\251\027\216\110\248\252\155\249\163\055\253\167\239\152\215\196\025\063\176\139\240\063\120\182\143\075\137\170\240\015\022\186\124\253\099\218\129\002\081\098\176\208\098\025\234\222\065\221\132\178\006\028\111\179\030\016\155\054\205\192\134\149\079\042\037\031\220\072\005\146\114\058\112\149\066\102\154\225\094\193\042\223\090\255\020\188\153\251\111\236\173\089\055\097\072\034\141\044\118\140\036\042\241\106\044\143\111\196\162\024\026\195\035\034\141\074\191\183\131\069\031\228\099\035\239\013\187\239\135\038\155\236\011\082\097\087\199\138\079\231\147\216\152\155\210\079\241\198\123\224\010\036\229\173\184\136\072\035\137\252\179\086\224\255\105\253\031\158\055\016\211\253\214\067\151\000\000\000\000\073\069\078\068\174\066\096\130",
        "\137\080\078\071\013\010\026\010\000\000\000\013\073\072\068\082\000\000\000\064\000\000\000\064\008\004\000\000\000\000\096\185\085\000\000\010\207\073\068\065\084\120\218\221\153\123\144\151\213\121\199\063\239\251\254\118\129\133\112\149\187\032\098\184\052\132\142\151\106\090\106\016\091\157\136\073\147\038\029\147\160\053\025\235\045\113\050\058\210\212\094\052\077\098\162\051\090\117\082\210\090\147\153\136\038\024\144\196\009\185\148\008\036\094\168\034\034\172\150\152\010\134\054\046\139\075\185\236\234\186\236\046\187\239\229\211\063\246\236\203\046\123\097\193\063\058\237\057\179\191\223\187\231\247\156\243\062\231\060\207\243\125\046\039\146\255\221\022\243\127\138\129\152\232\132\052\209\201\173\121\098\226\132\136\036\044\093\112\098\137\073\017\216\060\054\243\093\049\144\035\057\016\033\243\137\129\168\159\093\070\225\023\024\201\092\036\234\049\243\068\012\015\210\099\099\239\180\214\235\140\196\229\022\062\034\038\034\070\125\168\035\035\135\249\188\153\075\141\173\248\053\107\189\086\140\007\123\199\096\175\175\136\031\182\171\157\238\088\155\213\245\070\070\070\206\239\245\098\194\072\228\072\119\169\181\226\210\048\115\222\224\044\012\206\064\197\243\237\176\195\220\149\126\091\061\234\098\177\226\015\205\253\090\185\112\108\197\213\022\126\073\196\155\205\212\091\124\198\204\220\253\078\179\114\170\012\116\245\043\204\205\236\110\255\038\126\086\195\046\227\176\255\081\190\101\097\171\227\029\227\158\146\054\183\205\243\078\180\126\101\064\099\146\025\252\062\080\077\059\053\100\196\236\096\063\031\229\089\206\034\167\224\198\160\116\082\225\008\247\114\055\053\124\159\201\156\197\106\046\102\018\005\021\234\105\231\108\038\177\157\038\162\001\044\168\095\190\034\035\107\124\195\099\173\083\253\107\241\123\106\161\222\047\086\027\153\152\024\091\113\184\187\205\213\194\123\196\159\169\157\022\229\236\095\014\172\007\003\029\077\228\048\183\120\196\035\102\054\219\170\022\238\181\202\217\030\053\183\222\209\193\022\142\245\165\106\230\107\226\092\155\203\151\119\125\063\122\042\012\224\056\103\251\136\122\149\243\236\052\087\239\116\157\154\123\165\136\127\225\075\254\185\127\227\139\094\106\034\174\182\080\175\247\081\181\112\159\231\250\144\122\143\103\059\172\095\179\029\146\018\094\172\174\016\255\082\077\203\061\125\091\028\111\071\121\196\175\138\085\110\084\115\139\240\249\097\241\023\022\206\024\000\053\078\160\132\000\075\025\205\088\114\062\201\086\154\104\225\061\020\068\180\113\128\235\105\101\004\085\192\010\206\097\017\115\088\198\050\046\101\063\083\129\130\152\255\096\031\031\098\009\251\153\204\028\050\054\159\156\018\038\226\029\097\119\105\105\084\153\169\250\160\019\124\049\140\212\139\023\169\185\170\143\059\197\223\168\153\169\157\097\110\071\208\130\043\074\004\061\174\015\236\011\038\135\239\074\240\008\049\009\017\112\030\141\092\196\094\050\098\110\003\158\229\071\196\020\172\227\083\116\048\002\073\168\080\021\230\086\007\199\052\033\024\109\095\123\119\032\020\024\206\141\052\211\074\066\193\045\044\226\030\118\177\146\156\132\043\057\192\070\018\054\115\017\021\050\102\241\026\195\120\147\057\220\205\173\228\180\115\063\139\089\194\070\182\018\147\017\177\151\149\039\039\130\227\251\050\245\239\002\010\100\054\184\087\205\060\079\076\076\196\175\171\186\201\183\204\213\191\021\031\087\207\025\202\218\003\255\020\089\177\034\142\177\202\105\166\238\052\113\138\007\074\011\127\040\184\171\200\216\026\247\150\022\177\093\028\110\139\117\098\181\035\197\170\254\165\063\016\003\113\073\030\155\184\212\058\119\186\221\078\115\255\221\109\030\054\055\053\183\206\041\198\001\092\018\241\211\102\118\154\089\184\211\053\110\084\027\092\237\203\238\118\161\073\009\066\073\095\115\236\015\128\186\063\043\226\119\237\219\050\117\083\120\113\151\115\142\173\246\064\137\123\189\219\114\177\106\096\044\168\244\081\190\121\204\098\003\017\017\025\139\152\194\059\212\145\017\035\005\016\083\225\253\020\092\194\159\240\083\008\138\037\183\048\137\156\132\183\040\040\136\072\144\002\025\193\057\204\225\055\196\136\124\140\023\056\120\156\058\246\138\126\034\039\219\160\046\021\035\103\217\174\110\232\195\245\038\053\179\197\087\172\117\187\219\173\245\021\083\051\245\033\199\121\154\227\066\159\224\068\247\168\191\117\132\137\248\021\117\139\195\140\074\225\245\016\065\247\241\204\087\115\183\027\027\057\213\102\115\155\156\030\152\139\140\172\024\121\142\089\128\158\158\173\240\109\199\029\199\234\213\170\238\112\184\184\208\204\204\125\214\132\151\071\199\235\192\092\071\025\155\184\078\213\155\068\252\188\170\223\015\250\208\173\112\095\182\176\211\220\220\039\093\227\106\183\152\155\217\105\234\167\196\074\208\138\196\241\030\084\027\061\067\196\167\084\189\090\140\156\232\025\221\044\116\047\250\103\166\062\045\226\005\182\154\121\216\009\226\066\015\153\154\251\007\129\042\054\242\204\000\175\157\234\061\034\254\036\040\102\225\094\071\026\027\005\234\251\212\212\013\078\021\063\173\166\238\116\164\056\214\058\091\061\183\203\069\119\107\251\231\213\220\103\221\097\107\056\210\090\127\085\030\238\118\035\147\176\236\090\181\205\181\193\003\204\246\035\106\097\135\107\085\253\178\088\049\049\114\129\157\165\031\217\234\161\032\180\183\221\102\173\170\023\119\173\215\109\239\021\183\006\226\151\189\203\134\064\252\132\055\187\089\213\107\196\026\113\177\170\063\113\184\175\171\133\207\248\043\243\048\178\091\109\113\166\137\195\196\245\170\222\233\114\127\026\086\254\177\247\186\043\060\175\016\171\140\122\234\192\251\108\053\243\027\033\186\073\205\130\072\038\122\216\194\003\142\017\241\037\245\176\211\196\011\237\012\193\106\081\142\116\168\143\137\248\049\181\112\189\136\083\108\052\247\141\160\071\207\154\249\219\158\056\016\177\144\127\166\131\070\034\018\174\102\058\009\041\041\035\088\194\047\120\135\163\100\068\076\098\003\117\076\226\247\128\140\127\160\154\140\148\154\128\013\199\070\170\184\146\049\180\113\033\018\049\158\031\144\176\128\241\064\198\247\024\070\053\023\018\083\195\106\102\242\054\215\114\000\241\005\251\111\069\063\207\133\039\106\197\016\199\084\087\118\197\003\141\003\134\230\167\210\162\018\225\078\188\082\035\068\070\076\230\235\116\112\152\091\024\195\126\190\069\133\014\110\096\006\240\048\013\116\242\167\156\011\060\197\102\166\115\061\178\143\111\081\013\044\103\020\005\146\080\031\070\110\101\020\025\255\200\017\062\200\031\003\181\172\163\154\051\185\010\216\207\191\080\069\193\023\152\064\003\015\242\094\154\184\131\163\199\148\112\129\109\166\062\044\226\076\091\204\124\069\196\106\235\045\108\118\138\136\255\170\182\184\064\252\120\153\049\229\229\072\166\222\023\020\175\217\194\250\224\134\094\051\243\168\231\139\248\164\169\077\078\238\009\197\177\085\142\246\149\032\151\086\215\250\106\120\126\205\007\003\130\045\023\107\076\092\096\135\250\188\083\061\100\161\174\242\105\085\183\056\213\003\234\126\199\089\229\008\113\185\170\207\185\210\186\176\218\062\127\094\106\195\070\171\173\238\054\195\138\120\155\170\143\184\170\132\159\103\252\161\205\097\135\187\029\110\018\192\104\133\218\225\214\144\251\141\245\002\181\048\015\056\114\067\000\227\164\204\149\244\128\043\125\046\172\186\197\071\093\163\234\229\061\129\008\023\091\239\119\195\145\239\049\245\136\211\196\145\238\050\085\047\043\189\127\236\004\155\202\100\237\118\017\031\011\080\172\059\203\224\035\017\047\083\083\095\181\090\156\105\171\153\135\060\077\140\124\206\215\125\175\081\055\020\119\245\026\177\218\216\187\074\072\197\107\084\125\082\172\050\054\054\182\090\188\206\220\078\115\083\119\186\195\029\238\054\053\055\245\168\139\131\191\236\242\155\248\115\085\063\099\044\222\174\234\170\000\212\213\199\187\227\056\252\205\085\181\222\145\070\158\105\167\133\205\078\063\206\201\094\212\043\097\063\102\235\045\033\011\058\214\207\178\221\220\055\173\049\114\184\123\212\022\071\247\014\000\186\035\162\130\008\137\056\200\203\188\159\107\105\037\162\157\131\076\231\037\198\049\057\212\122\034\034\034\254\137\136\152\058\182\149\081\082\196\037\140\102\020\223\224\058\146\146\022\058\169\103\014\111\144\019\115\148\219\089\195\122\218\136\177\007\078\244\137\008\199\056\039\196\122\056\195\031\148\185\077\207\214\183\244\112\085\208\131\038\027\061\232\033\155\108\242\160\111\219\225\003\142\009\066\193\247\089\125\124\108\216\127\080\026\151\065\233\163\253\028\117\170\110\011\225\118\098\098\197\042\241\245\050\069\235\221\110\061\153\160\020\036\034\162\008\098\137\121\128\217\236\102\031\095\164\154\251\057\194\103\153\067\068\202\185\092\206\250\112\220\009\025\075\153\069\074\140\188\078\045\227\249\016\141\108\098\028\025\107\137\201\194\218\093\161\233\016\051\163\200\164\012\196\078\051\117\139\056\205\166\114\151\175\090\101\098\100\100\098\149\191\046\207\103\143\145\145\135\060\208\163\216\149\012\156\158\015\045\053\187\073\189\089\124\058\196\071\079\148\232\216\149\154\045\015\133\152\055\205\213\111\138\223\081\063\056\148\181\007\074\078\097\050\095\097\044\144\032\023\048\147\205\052\241\113\010\098\046\231\105\234\056\141\102\230\115\008\152\200\046\198\114\152\217\220\200\125\020\228\220\205\034\046\225\121\126\073\076\206\056\050\254\158\246\227\060\228\160\034\168\136\171\250\081\168\084\221\040\158\030\066\171\046\215\245\176\154\187\205\017\038\238\026\192\251\223\214\035\178\030\130\008\018\241\026\219\109\244\191\237\052\247\045\015\217\110\102\106\225\102\255\208\006\181\221\220\194\185\206\179\008\122\081\235\028\095\012\005\138\142\144\196\117\152\155\219\232\146\129\202\084\131\201\103\190\167\251\187\166\254\167\083\253\029\027\203\157\165\234\077\126\194\220\212\205\110\053\181\112\153\247\106\112\094\133\090\231\249\046\177\221\195\126\192\243\156\113\042\069\170\056\212\073\245\014\241\033\053\181\197\054\115\245\171\098\149\007\203\227\222\046\065\104\153\121\000\234\235\196\031\105\168\042\015\104\005\241\128\129\085\193\153\124\146\207\033\035\185\134\027\201\169\240\005\190\072\012\033\200\092\198\099\092\200\021\172\226\051\036\192\059\072\194\114\238\039\161\224\001\046\160\030\184\129\075\153\028\010\248\239\162\082\154\171\059\196\209\030\054\083\023\245\153\179\072\205\220\047\078\112\127\015\069\044\006\175\148\198\003\112\005\057\013\180\113\152\102\050\114\114\096\003\163\217\200\004\018\100\005\049\021\042\196\036\084\168\000\043\144\132\041\060\065\035\079\017\145\006\163\139\128\125\039\127\097\017\137\053\206\118\156\103\248\078\056\129\055\221\169\126\211\159\089\168\159\043\011\111\137\248\087\106\225\038\215\169\207\219\024\092\211\127\185\192\179\093\024\110\020\078\017\009\191\212\163\086\216\149\041\207\179\080\127\221\163\092\255\030\059\212\212\089\189\178\140\204\212\143\158\122\145\010\043\198\094\172\182\169\119\122\147\122\212\203\140\197\187\108\232\113\025\019\027\123\183\013\222\016\096\059\085\175\244\113\115\059\237\112\118\143\026\209\073\050\144\136\075\084\109\119\162\184\039\184\225\088\028\213\135\122\148\024\059\202\067\234\011\226\007\084\237\112\214\096\070\232\009\047\173\240\106\215\248\071\001\019\026\252\170\132\029\197\125\040\187\110\014\030\115\159\231\247\154\025\159\188\051\234\191\118\010\163\056\210\235\255\190\020\000\053\180\245\059\206\208\075\181\189\047\046\187\106\197\016\135\200\113\040\215\161\069\175\153\239\138\001\134\190\155\147\162\058\037\006\254\063\222\158\255\015\220\173\091\039\213\013\233\255\000\000\000\000\073\069\078\068\174\066\096\130",
        "\137\080\078\071\013\010\026\010\000\000\000\013\073\072\068\082\000\000\000\064\000\000\000\064\008\004\000\000\000\000\096\185\085\000\000\010\116\073\068\065\084\120\218\197\217\121\180\093\117\117\007\240\125\206\189\047\047\076\129\036\176\008\075\193\068\006\041\145\000\101\088\109\013\014\024\093\070\064\092\160\173\069\165\080\192\202\080\040\147\096\032\080\080\023\136\008\010\109\162\020\144\098\012\005\025\034\146\037\032\096\072\104\032\065\134\132\132\033\064\032\016\002\025\200\240\050\189\119\239\061\231\211\063\238\121\247\221\055\132\247\066\233\234\057\235\013\247\222\223\061\191\253\219\251\187\191\251\187\127\191\068\012\248\074\034\098\043\134\015\236\074\183\098\164\080\140\047\069\057\146\015\199\128\100\043\150\052\040\034\042\017\145\124\152\126\072\007\056\042\137\253\227\249\120\062\014\136\052\196\225\113\078\108\019\201\135\226\005\253\223\137\022\225\030\112\187\048\074\027\046\016\090\148\165\091\252\094\042\233\255\233\233\000\160\039\170\017\049\051\034\242\056\032\118\143\187\098\135\088\021\127\142\036\170\081\139\188\015\168\214\255\230\141\080\037\031\220\003\137\048\220\158\066\120\023\172\070\230\014\033\053\204\005\246\017\077\094\072\155\094\237\171\044\036\221\222\235\117\247\055\125\098\132\037\054\091\224\062\107\229\114\245\107\131\131\132\103\240\186\109\037\077\206\030\034\148\132\011\229\126\033\148\139\247\062\160\001\097\164\170\174\043\147\187\197\113\120\206\239\192\147\090\139\233\075\194\169\086\248\174\080\050\025\235\237\034\092\109\133\171\164\125\123\097\032\033\024\227\239\180\217\224\081\109\106\056\082\184\190\048\232\025\195\138\081\245\223\047\096\179\225\194\247\085\241\077\227\138\145\163\251\014\196\064\012\008\097\157\183\132\171\192\116\225\095\100\088\102\055\161\036\149\040\105\017\038\201\113\154\179\065\110\181\118\085\044\182\083\223\089\209\127\018\238\237\035\194\124\021\225\035\170\120\215\169\106\114\043\029\212\107\244\097\114\153\010\022\022\137\075\230\061\135\020\136\218\042\003\074\194\073\054\091\101\174\117\054\057\193\104\207\162\134\012\115\133\240\073\143\155\104\184\099\013\021\074\094\070\238\030\067\237\162\034\211\046\115\171\221\236\168\188\181\024\040\011\083\116\191\214\203\138\233\151\227\059\118\242\022\120\027\179\012\022\038\128\211\133\059\229\013\000\183\123\211\124\123\021\073\057\064\003\234\073\056\201\045\030\178\184\136\165\194\003\215\217\199\006\107\044\004\247\091\161\166\098\152\048\073\134\153\046\065\005\079\152\223\048\255\203\133\095\183\010\003\245\123\027\099\108\178\202\013\094\083\197\165\194\183\139\199\062\080\128\047\055\193\180\038\111\085\241\156\212\087\048\221\201\078\233\011\134\253\177\120\162\220\136\221\171\218\133\035\193\171\194\015\212\048\207\016\225\243\069\096\152\228\114\212\212\228\094\178\157\048\203\058\195\183\134\136\146\110\009\088\018\190\228\111\236\104\166\220\206\194\082\084\077\005\239\218\067\072\181\120\009\153\243\133\049\200\116\168\089\224\090\151\225\234\166\231\245\107\064\034\124\204\046\197\127\101\225\092\228\150\089\041\243\011\199\184\183\145\009\029\014\021\074\202\194\101\224\036\045\230\055\129\015\042\222\245\148\039\156\210\023\021\117\119\124\170\036\028\110\163\165\246\040\016\251\041\179\122\100\066\085\013\021\185\099\011\019\083\097\095\053\060\235\222\034\250\055\187\167\008\074\023\141\239\208\219\019\125\033\255\010\112\150\144\056\022\076\118\158\127\247\176\197\054\054\001\236\026\097\080\019\106\030\111\250\236\022\097\034\110\243\105\255\228\006\015\088\234\202\190\234\065\215\196\131\221\234\065\195\133\131\084\228\102\075\139\172\206\253\099\049\170\213\040\227\156\238\247\050\220\041\164\074\202\202\090\149\156\136\138\138\220\076\097\136\053\054\024\209\152\106\251\247\195\064\042\236\015\078\182\163\161\230\203\213\236\043\012\181\028\079\107\209\210\100\253\040\021\116\216\191\091\086\127\013\053\085\085\203\204\244\040\230\025\227\064\059\072\148\182\164\009\058\145\158\218\209\018\053\107\181\023\241\226\010\097\176\041\114\153\131\133\146\068\170\164\085\248\019\050\235\189\224\062\063\113\134\207\249\130\085\077\122\161\043\238\060\101\088\111\006\236\011\003\087\130\231\253\206\141\170\168\121\093\071\241\160\159\021\112\171\167\229\088\171\085\123\077\086\175\127\103\058\219\077\102\120\165\088\010\140\106\172\191\212\155\138\083\169\031\121\202\197\046\147\021\200\014\211\145\121\219\108\119\091\142\183\108\039\041\166\223\211\242\098\178\204\084\083\061\109\169\076\166\038\115\070\227\209\173\070\249\188\115\044\176\212\167\186\005\032\233\233\129\035\187\233\157\215\253\210\025\110\148\201\093\046\132\243\192\049\202\006\075\109\239\121\116\120\067\013\023\138\162\100\117\168\202\029\170\172\085\185\105\146\251\208\097\100\097\252\120\035\187\155\016\018\007\021\206\202\027\116\218\249\106\157\171\253\131\227\085\228\238\045\172\159\014\206\047\148\206\155\194\057\069\234\193\175\027\229\038\049\072\184\026\044\051\066\073\248\030\150\026\209\172\012\234\174\025\235\135\254\171\041\102\157\038\228\077\080\218\224\050\071\155\132\154\201\066\120\029\053\215\023\188\056\199\147\114\203\013\105\226\208\111\032\247\164\081\202\194\017\058\080\053\082\170\165\211\132\174\152\236\103\163\220\227\078\114\131\123\173\233\019\207\138\050\115\155\051\125\198\111\138\149\103\114\111\219\213\009\224\120\137\178\146\112\160\077\042\058\028\039\132\189\172\196\090\095\236\157\005\169\178\221\189\003\110\148\010\123\123\015\175\186\208\173\102\088\222\195\023\121\131\227\059\013\202\124\077\216\198\187\184\079\104\145\216\217\146\134\241\143\058\222\115\168\186\084\008\195\028\165\165\190\244\206\196\154\134\138\042\218\092\105\049\114\055\023\074\224\069\153\220\117\110\183\164\105\250\238\222\089\097\129\041\150\200\109\178\159\144\120\004\092\224\196\038\065\066\213\253\198\123\000\215\214\103\238\228\193\095\201\124\207\024\055\090\221\052\124\153\127\245\007\112\145\016\014\150\201\205\118\185\007\044\232\211\148\122\239\052\219\012\100\166\021\225\125\088\021\191\246\221\038\175\156\221\101\064\034\164\246\045\162\242\091\029\184\222\095\185\195\186\098\240\084\097\144\022\137\185\088\040\132\043\040\200\040\183\178\008\071\222\228\161\076\110\181\055\252\201\029\054\099\158\086\033\220\047\195\221\082\045\061\153\176\164\236\154\066\100\213\045\191\072\005\115\012\146\074\148\133\011\192\103\029\087\096\191\110\196\037\246\246\005\183\201\155\160\218\243\090\107\129\223\187\214\010\044\238\082\200\093\236\052\072\248\050\120\193\080\169\196\183\180\097\101\161\121\234\063\123\104\199\060\107\229\088\084\104\224\231\132\086\207\202\240\117\163\157\174\134\014\109\013\191\116\191\054\122\194\237\198\009\105\119\029\184\151\055\109\116\152\144\248\044\216\228\139\194\160\130\058\082\225\143\077\237\198\190\090\172\005\099\061\220\136\108\008\079\096\181\049\198\250\142\117\200\026\084\213\101\078\135\145\146\158\098\108\023\031\043\072\228\096\109\114\151\117\083\076\131\165\142\069\135\138\220\004\131\133\201\168\090\015\110\016\090\180\042\057\013\156\040\132\169\114\153\127\054\222\185\022\201\027\225\233\101\064\039\037\117\186\251\115\214\121\197\207\156\226\112\031\045\032\020\238\110\016\239\006\239\120\194\092\089\177\170\233\018\229\194\087\187\106\195\042\047\217\080\176\199\077\066\152\040\183\217\049\078\244\155\158\033\232\052\033\045\186\162\196\209\077\081\091\231\021\143\248\185\219\011\039\182\245\104\218\051\127\182\067\131\227\075\194\157\133\106\126\218\131\054\201\109\052\195\226\162\188\159\213\181\224\045\245\068\037\169\093\205\178\194\114\029\221\196\101\021\127\052\194\039\140\119\154\235\061\228\077\085\252\135\048\088\073\073\170\044\113\036\114\151\008\097\178\092\174\102\145\249\222\086\245\148\193\090\234\069\235\253\090\242\080\054\220\072\171\100\174\243\043\203\084\085\228\054\027\217\109\252\033\069\215\056\164\091\074\111\103\009\094\179\163\146\035\144\155\038\010\149\217\214\040\089\091\232\011\182\177\079\067\064\028\135\199\132\143\090\042\083\085\147\027\047\213\082\200\209\178\240\024\114\143\185\166\192\075\189\032\255\000\124\093\216\214\034\153\013\246\148\216\205\077\078\232\018\040\125\201\242\157\204\209\110\161\233\126\236\036\011\229\142\048\212\107\141\218\199\111\155\170\126\073\217\140\038\108\179\209\075\166\187\201\076\085\111\248\184\084\248\041\248\219\254\059\163\084\216\167\087\169\121\196\188\130\221\038\120\005\109\118\110\170\250\191\044\042\099\205\154\030\223\252\055\195\010\049\251\009\175\152\109\023\137\180\040\214\091\108\205\082\225\219\166\184\203\235\061\192\151\153\212\112\236\169\066\089\139\112\081\019\056\127\236\096\055\200\189\224\105\235\172\245\215\013\041\091\039\179\173\106\078\195\163\054\058\218\233\094\083\083\145\091\047\236\236\046\057\102\021\228\253\247\197\246\068\125\247\104\161\112\024\038\011\031\111\080\120\239\134\119\064\251\003\071\097\162\048\206\070\181\034\251\175\243\002\106\114\053\159\020\062\173\067\197\070\135\011\239\129\003\013\151\251\131\174\126\035\105\066\215\000\060\080\223\021\153\236\071\150\201\253\133\253\011\194\169\054\064\118\150\009\050\156\111\119\043\229\168\248\170\112\051\170\222\241\160\138\183\140\181\123\189\220\246\119\247\181\047\116\105\035\238\075\173\065\174\226\072\047\162\230\155\194\161\133\236\088\012\238\180\201\058\099\205\105\042\198\117\162\094\232\113\211\186\107\224\129\101\193\104\015\121\204\091\069\039\092\211\238\228\198\214\228\073\202\118\050\023\179\193\029\194\133\052\058\168\220\050\107\186\201\251\075\155\128\184\085\187\100\173\102\201\180\203\173\016\198\021\235\157\033\132\109\141\022\190\239\231\090\149\133\101\133\169\085\076\051\204\055\240\178\059\189\108\129\209\091\238\011\183\156\005\101\225\146\166\118\227\073\176\070\110\179\081\221\028\090\018\206\085\195\243\142\080\195\122\131\141\040\078\022\182\237\031\007\125\111\081\133\067\228\058\240\162\101\114\188\237\047\093\140\204\068\161\165\216\156\109\021\142\069\085\187\131\133\057\005\076\135\202\060\211\087\039\056\048\003\074\141\126\113\189\033\046\146\171\026\039\236\087\128\174\147\134\083\097\156\142\194\079\063\041\186\200\170\014\111\168\090\236\060\099\063\152\001\245\142\249\135\230\250\146\048\026\076\144\010\103\154\211\216\245\238\220\202\207\112\177\151\112\134\133\013\113\210\153\009\219\191\127\014\244\191\081\089\146\248\079\075\029\222\107\143\179\206\024\075\241\083\225\051\141\221\163\076\110\145\107\076\247\134\041\221\250\228\173\052\160\212\132\222\109\155\132\107\218\227\056\099\124\145\102\243\084\085\139\118\229\057\033\108\247\065\136\104\203\039\096\091\174\026\101\097\162\026\174\050\216\074\053\124\075\218\159\243\007\122\106\214\121\002\214\247\137\087\026\165\136\136\024\030\165\120\052\046\138\246\088\020\165\136\216\045\242\040\015\232\128\211\255\254\078\132\022\071\025\042\145\056\192\127\187\181\199\065\214\251\220\201\135\126\026\253\127\118\120\221\095\144\074\197\241\100\026\073\164\003\063\212\253\127\247\192\255\000\071\011\067\131\037\187\080\070\000\000\000\000\073\069\078\068\174\066\096\130",
        "\137\080\078\071\013\010\026\010\000\000\000\013\073\072\068\082\000\000\000\064\000\000\000\064\008\004\000\000\000\000\096\185\085\000\000\010\103\073\068\065\084\120\218\189\217\123\148\213\213\117\007\240\253\187\119\134\167\138\168\008\075\091\031\212\016\121\036\090\095\075\093\218\104\011\077\180\105\176\218\170\073\022\141\093\049\024\211\212\064\084\162\172\106\092\169\248\136\171\081\099\187\098\212\165\024\072\162\070\227\147\218\016\155\026\241\129\160\168\096\084\208\018\064\094\066\069\096\102\128\185\143\223\167\127\220\195\143\059\048\224\064\180\191\251\199\220\057\247\252\206\217\103\063\190\251\187\247\201\196\110\063\089\136\136\082\228\241\017\060\165\061\120\071\156\025\071\069\030\089\100\081\218\163\021\186\174\214\227\079\166\164\044\092\135\078\039\043\139\063\252\083\218\045\089\243\200\163\037\190\016\245\232\021\095\137\122\028\018\015\198\061\209\055\178\143\095\003\153\080\114\164\086\225\159\145\155\233\004\043\192\112\161\085\105\207\052\208\211\137\037\225\094\085\243\093\227\038\212\117\170\096\131\111\043\039\099\100\031\183\000\079\217\250\228\197\183\014\135\011\225\012\135\237\153\008\061\157\216\162\213\126\190\108\173\058\168\099\150\169\120\080\184\009\203\013\145\021\034\100\133\073\050\045\187\050\079\207\061\160\161\135\077\022\057\219\010\117\124\077\073\155\141\126\009\106\014\045\102\102\061\055\073\079\183\063\197\165\062\233\112\060\036\210\150\211\133\219\146\041\022\056\185\203\198\253\012\075\223\014\116\185\225\066\041\005\241\110\011\144\009\135\169\097\147\023\241\136\048\017\204\242\167\222\084\195\012\251\011\045\105\126\102\128\023\213\140\147\041\187\019\207\200\180\118\175\149\158\008\144\025\146\002\142\170\118\247\187\029\185\118\237\168\185\181\176\113\041\069\196\040\240\176\076\248\129\170\087\132\112\156\191\218\115\019\028\226\066\051\116\116\019\007\053\035\149\132\211\028\083\204\223\219\010\185\039\133\191\182\002\235\244\055\025\092\043\186\026\098\231\219\150\181\052\249\116\227\239\080\019\180\165\056\200\229\222\246\064\242\138\047\161\195\159\027\107\127\033\060\139\085\158\073\066\214\205\067\013\139\082\072\239\084\128\108\039\033\179\109\116\157\247\092\109\141\026\038\043\217\168\226\006\237\242\180\197\115\250\040\251\017\114\109\174\118\180\247\147\166\088\231\204\237\119\232\046\220\026\083\046\112\151\033\105\172\085\056\199\229\250\235\163\230\013\225\046\240\184\112\101\058\101\197\247\044\081\179\209\126\194\120\228\190\044\012\183\078\221\022\185\133\246\218\254\252\093\005\200\132\065\041\154\135\129\059\069\130\145\163\193\034\063\199\163\194\215\193\124\067\060\166\130\119\157\038\076\195\006\071\024\107\190\026\046\243\023\218\019\108\229\022\155\096\216\206\157\048\147\025\108\153\014\163\132\161\218\084\253\066\104\209\226\010\079\039\203\083\177\196\004\227\212\241\129\119\192\108\007\011\101\087\160\234\127\011\055\093\173\146\222\090\153\220\182\195\052\173\205\193\184\205\198\173\202\070\128\175\009\097\062\158\075\056\015\119\184\200\127\023\011\110\046\004\226\110\189\133\222\194\088\084\117\122\212\103\204\041\126\175\024\167\183\089\201\015\058\244\111\130\236\237\124\160\183\021\114\109\126\239\053\235\240\158\125\100\198\200\213\092\041\132\079\185\206\252\034\020\235\218\211\120\073\073\024\161\134\169\066\031\175\200\117\170\089\239\116\225\116\091\172\113\154\137\078\233\010\071\091\061\124\132\159\024\175\213\175\208\105\169\101\106\114\117\159\022\250\251\000\247\106\073\104\214\098\180\123\172\087\197\237\034\169\052\019\246\182\018\143\025\233\045\084\193\022\179\093\111\169\013\070\116\159\011\050\153\126\022\131\255\177\026\243\132\048\001\053\239\121\221\012\237\152\147\206\217\146\094\189\181\136\131\150\132\024\153\048\023\043\172\074\234\126\191\009\184\086\186\216\039\182\135\161\109\002\252\190\105\234\102\223\053\212\081\114\117\107\173\077\227\239\217\187\080\094\031\101\231\161\110\149\163\010\224\234\045\115\071\129\143\252\208\000\055\104\126\218\252\083\119\064\084\018\070\153\102\158\154\186\186\028\029\158\215\129\031\011\003\076\069\221\136\052\183\177\192\237\114\053\084\061\101\188\033\105\193\159\163\162\170\226\155\194\190\022\226\092\231\121\216\007\224\205\093\033\225\126\214\054\097\124\003\108\151\249\156\112\054\056\075\073\139\022\097\128\071\138\232\110\060\239\123\192\217\238\075\150\175\219\098\182\107\205\192\183\210\234\007\249\166\187\141\236\094\128\076\056\220\028\021\053\119\059\195\116\075\084\211\009\089\232\081\021\092\042\244\017\014\243\074\083\074\154\109\110\023\161\217\210\244\255\022\151\056\206\222\187\038\036\037\153\211\172\074\011\156\035\132\127\080\235\162\141\154\220\127\025\042\252\089\154\121\139\135\228\184\085\230\120\191\081\085\081\149\123\194\225\078\055\181\072\224\048\199\190\202\090\187\035\103\145\136\196\229\104\243\160\042\110\050\209\038\157\054\249\190\203\204\213\150\108\205\102\051\109\198\006\147\132\107\192\243\194\023\172\082\083\149\107\119\064\090\122\160\113\030\177\041\137\048\106\199\044\176\077\128\076\166\175\137\062\035\156\224\217\066\238\037\014\018\194\157\133\049\182\038\215\005\078\082\242\089\176\212\141\077\191\112\066\066\213\198\006\159\240\117\239\120\182\216\190\180\061\039\218\081\166\007\117\098\131\023\177\201\023\093\147\108\058\197\093\214\055\025\230\085\211\011\056\174\099\125\154\121\126\210\105\166\172\151\176\191\133\042\038\011\229\036\068\214\157\000\153\086\045\134\152\013\150\059\070\248\138\053\005\251\031\043\132\227\085\187\120\198\086\154\086\247\170\225\246\209\142\171\011\118\216\034\156\148\112\228\182\148\045\014\053\104\071\040\142\098\250\213\096\158\131\133\208\215\203\058\241\174\099\133\094\090\244\178\020\143\251\182\055\116\036\168\165\174\230\098\189\083\002\251\169\146\178\076\089\248\219\164\189\123\245\213\075\024\163\195\050\071\052\147\146\102\206\147\025\097\161\023\012\020\090\125\202\219\224\101\007\023\074\013\207\097\134\016\174\077\120\039\057\232\042\055\251\093\114\202\134\183\095\138\154\186\105\105\135\115\108\145\227\204\102\064\222\222\003\122\201\210\118\175\130\039\236\093\076\047\011\083\177\088\201\068\029\106\077\041\121\027\014\172\119\156\144\165\138\161\193\026\190\101\095\151\166\255\110\072\001\153\125\024\037\187\218\102\015\021\244\180\148\196\186\010\171\252\172\192\192\058\218\093\153\112\032\087\083\083\245\132\167\080\177\200\169\062\111\053\086\162\166\211\165\031\078\074\179\162\184\088\234\029\215\059\177\048\081\111\101\127\147\182\174\097\149\191\215\134\220\145\194\177\086\021\094\209\160\033\076\022\194\008\235\139\209\185\070\203\092\229\007\250\053\142\187\179\082\052\156\087\188\052\219\119\012\077\191\140\065\077\069\238\105\003\132\119\193\223\217\199\076\021\204\115\187\213\069\154\098\169\031\122\094\077\205\107\078\114\029\106\201\184\103\053\246\233\174\030\200\180\042\059\208\051\054\020\170\110\247\164\243\157\101\133\186\154\186\138\039\156\109\128\255\064\238\254\148\015\030\049\064\216\183\168\002\182\121\070\135\083\132\240\141\052\050\195\129\013\109\239\170\034\106\053\216\196\110\028\077\019\086\046\111\202\136\183\036\174\016\126\140\014\055\122\001\117\117\084\180\249\149\009\222\148\219\232\198\157\249\064\073\102\188\231\092\107\084\026\121\002\147\093\096\166\170\170\154\154\118\023\057\222\173\022\117\129\162\045\137\106\100\090\100\169\120\029\041\028\187\093\138\039\183\032\081\187\110\235\130\001\005\184\188\104\162\127\075\020\051\076\151\171\170\226\146\052\187\175\177\126\102\093\082\118\003\128\179\020\172\159\075\232\055\074\127\191\197\026\211\173\065\085\174\046\183\220\211\062\221\136\135\237\053\080\242\141\046\137\180\226\050\199\152\095\016\013\038\043\235\085\000\201\072\029\114\028\175\069\239\212\202\010\071\052\065\118\046\215\161\143\001\254\177\011\144\207\235\078\128\134\252\251\057\175\041\112\182\097\221\044\239\225\129\052\043\083\214\090\000\214\164\226\253\178\076\063\203\177\196\020\015\121\083\029\227\245\053\196\026\188\108\086\130\231\110\005\104\124\046\193\195\190\234\049\213\034\160\238\212\199\124\188\092\148\021\101\161\236\121\185\154\077\102\024\103\096\050\101\217\211\120\067\008\163\147\230\182\062\183\009\231\187\076\175\134\209\187\250\064\217\021\110\049\017\011\244\019\174\084\085\213\137\123\132\190\102\099\173\129\169\245\020\014\052\051\121\249\214\002\108\170\209\122\009\063\081\211\105\164\178\079\170\224\117\247\155\105\185\186\057\221\167\227\134\237\134\023\118\187\207\159\152\214\020\205\255\105\146\149\168\203\029\149\082\235\177\022\022\091\111\182\178\248\190\192\141\102\097\139\195\100\250\091\156\010\218\240\061\172\179\143\242\182\250\176\171\006\250\186\195\242\038\102\095\197\066\075\011\130\057\095\029\231\042\009\231\104\079\162\109\194\102\071\251\146\021\077\240\115\179\083\211\177\094\083\181\220\062\074\078\177\220\244\174\204\112\071\251\015\116\182\213\234\105\251\023\012\244\239\168\185\199\031\057\086\093\238\187\194\191\036\034\050\081\075\114\216\049\194\098\109\174\242\018\222\213\187\168\024\031\199\162\132\253\253\118\221\035\106\088\246\179\218\083\075\161\209\092\186\069\142\083\133\227\193\219\030\047\076\053\078\120\185\136\131\070\225\209\219\089\014\109\226\016\131\092\238\200\238\248\096\119\072\088\242\253\038\175\093\228\139\126\155\116\049\073\201\064\115\229\233\196\115\092\136\021\202\126\153\170\200\233\234\102\119\211\212\233\174\229\185\075\036\204\177\209\163\073\136\118\183\090\143\159\010\097\047\195\157\108\163\229\254\088\248\013\158\181\169\128\151\138\117\166\056\177\040\096\123\208\172\221\049\023\220\128\133\078\112\144\138\186\039\029\032\252\078\238\165\038\038\119\168\065\074\194\216\038\100\107\142\245\185\166\024\182\083\045\124\104\159\112\132\189\132\065\222\087\119\145\080\246\058\218\012\072\070\218\186\236\048\115\213\241\150\014\212\093\236\102\109\005\041\089\170\095\115\039\164\231\002\108\069\185\062\222\196\133\050\225\171\086\186\190\073\003\101\097\180\213\200\077\051\048\209\146\177\194\002\021\247\089\131\217\041\055\236\129\006\074\073\242\161\206\040\198\246\218\014\049\191\083\116\139\038\136\212\144\156\034\044\177\078\024\236\243\246\237\089\191\188\231\215\021\205\167\063\051\181\027\166\096\149\240\035\212\045\054\073\205\075\031\221\133\069\115\123\061\235\162\159\035\044\213\097\076\058\251\147\201\024\141\172\185\216\036\131\139\050\236\035\187\049\233\190\161\025\078\108\002\223\122\097\150\233\069\121\246\161\159\150\061\186\104\203\098\109\068\148\227\128\184\050\242\040\199\178\024\028\189\162\020\227\098\175\056\055\134\197\175\035\194\071\127\113\217\085\011\173\194\089\224\023\246\247\150\092\238\130\029\028\246\099\049\193\054\033\250\249\215\212\003\250\117\162\229\141\094\098\233\255\071\128\109\052\174\100\180\014\029\254\050\213\021\187\241\118\230\015\185\120\206\162\028\162\030\089\136\067\034\098\089\186\089\223\157\037\068\124\052\183\240\249\158\093\233\255\031\222\011\000\126\028\203\236\205\000\000\000\000\073\069\078\068\174\066\096\130"
    }
    local buckets, unavailable = {}, false
    for i = 1, #textures do buckets[i] = { used = 0, last = 0 } end

    function Config.endCrystals()
        local any = false
        for _, b in ipairs(buckets) do
            for i = b.used + 1, b.last do
                local st = b[i]
                st.image.Visible, st.visible = false, false
            end
            if b.used > 0 then any = true end
            b.last, b.used = b.used, 0
        end
        Config.crystalsActive = any
    end

    function Config.clearCrystals()
        for _, b in ipairs(buckets) do
            for i = 1, #b do
                local image = b[i].image
                pcall(function() image:Remove() end)
            end
        end
        buckets = {}
        Config.crystalsActive = false
    end

    function Config.snowCrystal(sc, r, spin, alpha)
        local d = math.clamp(math.floor(r * 3.8 + 0.5), 4, 32)
        local radius = d * 0.5
        if Config.maskCircle(sc, radius) then return end
        local x, y = sc.X, sc.Y
        if not unavailable then
            local k = math.floor(spin * (18 / math.pi) + 0.5) % 6 + 1
            local b = buckets[k]
            local i = b.used + 1
            local st = b[i]
            if not st then
                local image
                local ok = pcall(function()
                    image = Drawing.new("Image")
                    image.Visible = false
                    image.Data = textures[k]
                end)
                if ok then
                    st = { image = image }
                    b[i] = st
                else
                    if image then pcall(function() image:Remove() end) end
                    unavailable = true
                end
            end
            if st then
                b.used, Config.crystalsActive = i, true
                local px, py = x - radius, y - radius
                if st.x ~= px or st.y ~= py then
                    st.image.Position = Vector2.new(px, py)
                    st.x, st.y = px, py
                end
                if st.d ~= d then st.image.Size = Vector2.new(d, d); st.d = d end
                paint(st.image, st, COL_SNOW_CORE, alpha)
                return
            end
        end
        drawSnowflakeShape(x, y, radius, spin, alpha)
    end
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
    px, py, pz = Config.cameraX, Config.cameraY, Config.cameraZ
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
    local dx, dz = x - Config.centerX, z - Config.centerZ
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
local function outside(p,r,x,y,z)
    return p.span~=r or math.abs(p.homeX-x)>r
        or math.abs(p.homeZ-z)>r or math.abs(p.originY-y)>65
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

local function projectParticle(f,dx,dy,dz)
    if f.CachedOccluded and f.CheckAt and elapsed < f.CheckAt and f.OcclusionEpoch==Config.occlusionEpoch then return nil, false end
    if fast then return screenXYZ(dx,dy,dz) end
    return Config.projectVisible(f.Position)
end

local function canSee(f, pos, camera)
    if not f.CheckAt or elapsed >= f.CheckAt or f.OcclusionEpoch~=Config.occlusionEpoch then
        f.CheckAt = elapsed + SNOW_OCCLUSION_INTERVAL * randf(0.92,1.08)
        f.OcclusionEpoch = Config.occlusionEpoch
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

    local span = math.min(Config.SNOW_RADIUS, math.max(8, Config.MAX_RENDER_DISTANCE * 0.8))
    local cx,cy,cz=Config.centerX,Config.centerY,Config.centerZ
    local ex,ey,ez=Config.cameraX,Config.cameraY,Config.cameraZ
    for _, f in ipairs(s_flakes) do
        if not f.Position or outside(f,span,cx,cy,cz) then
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

            local pos = f.Position
            local x, y, z = pos.X, pos.Y, pos.Z
            local dx,dy,dz=x-ex,y-ey,z-ez
            local distSqr = dx * dx + dy * dy + dz * dz

            local rx,rz=x-cx,z-cz
            local radial2=rx*rx+rz*rz
            if radial2 <= maxRenderSqr and radial2 < fadeLimit and inFront(dx, dy, dz) then
                local sc, onScreen = projectParticle(f,dx,dy,dz)
                if onScreen then
                    if canSee(f, f.Position, camera) then
                        Config.drawDepth = Config.depthDelta(dx,dy,dz)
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
                            else
                                Config.snowCrystal(sc, screen_r, f.Spin, alpha * 0.89)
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
    drop.ProbeLeft, drop.Impact, drop.impactPos, drop.impactY, drop.CheckAt = nil,nil,nil,nil,nil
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
    local centerDepth=Config.depthAt(center)
    Config.drawDepth=centerDepth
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
            Config.drawDepth=centerDepth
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

    if not rainDir or Config.lastRainAngleX~=angleX or Config.lastRainAngleZ~=angleZ then
        rainDir=Vector3.new(math.tan(math.rad(angleX)),-1,math.tan(math.rad(angleZ))).Unit
        Config.lastRainAngleX,Config.lastRainAngleZ=angleX,angleZ
        Config.rainOffset=nil
        Config.distantTail=nil
    end
    ensureDropsCount(target)
    local length=Config.RAIN_LENGTH*size
    if not Config.rainOffset or Config.rainOffsetLength~=length then
        Config.rainOffset=rainDir*length
        Config.rainOffsetLength=length
    end
    local rainOffset=Config.rainOffset
    local travel = Config.RAIN_BASE_SPEED * speedMul * dt
    local dirX,dirY,dirZ = rainDir.X,rainDir.Y,rainDir.Z
    local slopeX, slopeZ = dirX / -dirY, dirZ / -dirY
    local minimum = (Config.Mode == "Drizzle" and 3.2 or 6.5) * size
    local minSquared = minimum * minimum
    local maxRenderSqr = Config.MAX_RENDER_DISTANCE * Config.MAX_RENDER_DISTANCE

    local span = math.min(Config.RAIN_RADIUS, math.max(8, Config.MAX_RENDER_DISTANCE * 0.8))
    local width = math.max(1, math.floor(size * (Config.Mode == "Drizzle" and 1.1 or 1.6) + 0.5))
    local cx,cy,cz=Config.centerX,Config.centerY,Config.centerZ
    local ex,ey,ez=Config.cameraX,Config.cameraY,Config.cameraZ
    for _, drop in ipairs(drops) do
        local show = false
        if not drop.Position or outside(drop,span,cx,cy,cz) then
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
                local span = math.max(distance, (drop.Position.Y - drop.floorLimit) / -dirY)
                drop.Impact = raycastVisible(drop.Position, rainDir * span, groundParams)
                drop.impactPos = drop.Impact and drop.Impact.Position
                drop.impactY = drop.impactPos and drop.impactPos.Y
            end
            local p = drop.Position
            local y = p.Y + dirY * distance
            local hit = drop.Impact and y <= drop.impactY and drop.Impact
            if not hit then
                drop.Position = Vector3.new(p.X + dirX * distance, y, p.Z + dirZ * distance)
            end
            if hit or drop.Position.Y <= drop.floorLimit then
                if hit then startSplash(drop, hit) end
                respawn(drop)
            else
                local top = drop.Position
                local x,y,z = top.X,top.Y,top.Z
                local dx,dy,dz=x-ex,y-ey,z-ez
                local rx,rz=x-cx,z-cz
                if inFront(dx,dy,dz) and rx*rx+rz*rz<=maxRenderSqr and
                   not (drop.CachedOccluded and drop.CheckAt and elapsed < drop.CheckAt and drop.OcclusionEpoch==Config.occlusionEpoch) then
                    local a, visible
                    if fast then a,visible=screenXYZ(dx,dy,dz) else a,visible=Config.projectVisible(top) end
                    if visible then
                        local bottom = top + rainOffset
                        if drop.Impact and bottom.Y < drop.impactY then bottom = drop.impactPos end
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
                            if not drop.CheckAt or elapsed >= drop.CheckAt or drop.OcclusionEpoch~=Config.occlusionEpoch then
                                drop.CheckAt = elapsed + OCCLUSION_INTERVAL * randf(0.92,1.08)
                                drop.OcclusionEpoch = Config.occlusionEpoch
                                -- A long streak straddling a wall edge needs both endpoint
                                -- tests; short ones retain the original inexpensive midpoint.
                                if len2>24*24 then
                                    drop.CachedOccluded = isOccluded(top, camera) or isOccluded(bottom, camera)
                                else
                                    drop.CachedOccluded = isOccluded((top + bottom) * 0.5, camera)
                                end
                            end
                            if not drop.CachedOccluded and not Config.maskLine(a, b, width, Config.depthDelta(dx,dy,dz), Config.depthAt(bottom)) then
                                if drop.LastSize ~= size then
                                    drop.Line.Thickness = width
                                    drop.LastSize = size
                                end
                                if drop.LastVisibility ~= visibility or drop.LastFade ~= Config.weatherPaintAlpha then
                                    drop.Line.Transparency = opacity(drop.Strength)
                                    drop.LastVisibility, drop.LastFade = visibility, Config.weatherPaintAlpha
                                end
                                local ax,ay,bx,by=a.X,a.Y,b.X,b.Y
                                if drop.RenderAX~=ax or drop.RenderAY~=ay then
                                    drop.Line.From,drop.RenderAX,drop.RenderAY=a,ax,ay
                                end
                                if drop.RenderBX~=bx or drop.RenderBY~=by then
                                    drop.Line.To,drop.RenderBX,drop.RenderBY=b,bx,by
                                end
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
-- Keep only positions seen by the firefly's existing world-visibility probes.
-- Reproject them for this camera; never drag old screen pixels along with it.
do
    local generation, budget = 0, 0
    function Config.switchFlyTrails(v)
        Config.fireflyTrails = v
        generation = generation + 1
    end
    function Config.beginFlyTrails()
        budget = quality == "High" and 78 or quality == "Low" and 20 or 46
    end
    function Config.markFlyTrail(f, p)
        local h = f.trailHistory
        if f.blocked then
            if h then h.count = 0 end
            return
        end
        if not h then h = {last = 0, count = 0}; f.trailHistory = h end
        if h.generation ~= generation then h.count, h.generation = 0, generation end
        if h.count > 0 then
            local old = h[h.last]
            local dx, dy, dz = old.p.X - p.X, old.p.Y - p.Y, old.p.Z - p.Z
            if elapsed - old.t > 0.72 or dx*dx + dy*dy + dz*dz > 6.25 then h.count = 0 end
        end
        local slot = h.last % 4 + 1
        local node = h[slot]
        if not node then node = {}; h[slot] = node end
        node.p, node.t, node.camera = p, elapsed, frameCamera
        h.last, h.count = slot, math.min(4, h.count + 1)
    end
    function Config.paintFlyTrail(f, head, x, y, z, r, light, tint)
        local h = f.trailHistory
        if not h or h.generation ~= generation or h.count == 0 or budget <= 0 or light < 0.09 or not Config.drawDepth or Config.drawDepth <= 0 then return end
        local slot, a, da = h.last, head, Config.drawDepth
        local cm, limit = frameCamera, quality == "Low" and 2 or 4
        local newerAge, bloom = 0, quality ~= "Low"
        local glow = Config.fireflyTrailGlow or 1
        if glow<=0 then return end
        for _ = 1, math.min(h.count, limit) do
            local n = h[slot]
            local age = elapsed - n.t
            if age > 0.82 or budget <= 0 then break end
            local cp, p = n.camera, n.p
            local mx, my, mz = cm.X-cp.X, cm.Y-cp.Y, cm.Z-cp.Z
            local dx, dy, dz = x-p.X, y-p.Y, z-p.Z
            if mx*mx + my*my + mz*mz > 3.24 or dx*dx + dy*dy + dz*dz > 6.25 then break end
            local b, ok = project(p)
            if not ok or not b then break end
            local db = Config.depthAt(p)
            if not db or db <= 0 then break end
            local u, v = a.X-b.X, a.Y-b.Y
            local span = u*u + v*v
            if span > 1156 then break end
            if span > 0.36 then
                local fade = 1 - (newerAge + age) / 1.64
                local power = light * fade * fade
                if bloom and power > 0.23 and budget >= 2 then
                    stroke(a, b, tint, math.max(2.2, r*1.65)*(0.7+0.3*glow), math.min(1,0.14*power*glow), da, db)
                    budget = budget - 1
                    bloom = false
                end
                stroke(a, b, tint, math.max(1, r*(0.34 + 0.32*fade))*(0.8+0.2*glow), math.min(1,0.76*power*glow), da, db)
                budget = budget - 1
            end
            a, da, x, y, z, newerAge = b, db, p.X, p.Y, p.Z, age
            slot = (slot + 2) % 4 + 1
        end
    end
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
    if Config.fireflyTrails then Config.beginFlyTrails() end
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
                        pos = pos or Vector3.new(cx + x, cy + y, cz + z)
                        f.blocked = isOccluded(pos, camera)
                        if Config.fireflyTrails then Config.markFlyTrail(f, pos) end
                        f.check = elapsed + (low and 0.28 or 0.18) + 0.045 * f.rate
                    end
                    f.lastSeen = elapsed
                    if not f.blocked then
                        Config.drawDepth = Config.depthDelta(dx, dy, dz)
                        local pulse = 0.5 + 0.5 * sin(elapsed * f.pulse + f.phase)
                        local light = (0.44 + 0.56 * pulse * pulse) * math.min(1, edge / 3, dist2 / 4)
                        local r = size * f.radius * math.clamp(24 / (math.sqrt(dist2) + 6), 0.72, 1.72)
                        if Config.fireflyTrails then Config.paintFlyTrail(f, sc, cx+x, cy+y, cz+z, r, light, f.color) end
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
local fieldZoom, fieldCursor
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
        fieldZoom, fieldCursor = nil, 0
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
    -- The close field keeps its original spacing. At a distant camera,
    -- redistribute the same far-particle budget across the visible world.
    local precipitation = rain or mode == "Snow" or mode == "Blizzard"
    local adaptive = false
    local layoutX, layoutZ = cx, cz
    if precipitation and tanX and tanY then
        local dx, dy, dz = px-cx, py-center.Y, pz-cz
        local zoom2 = dx*dx + dy*dy + dz*dz
        local threshold = fieldZoom and 55 or 70
        adaptive = zoom2 > threshold*threshold
        if adaptive then
            local wanted = math.clamp(math.sqrt(zoom2)*math.max(tanX,tanY)*0.93, start*2.2, limit)
            -- A spacing band with hysteresis prevents repeated re-seeding
            -- when the camera fluctuates between nearby zoom levels.
            if not fieldZoom or wanted > fieldZoom*1.25 or wanted < fieldZoom*0.78 then
                fieldZoom = wanted
            end
            if viewY and viewY < -0.22 and dy > 0 then
                local t = dy / -viewY
                local sx,sz = dx + viewX*t, dz + viewZ*t
                local mag2 = sx*sx+sz*sz
                local shift = math.min(limit*.32,fieldZoom*.6)
                if mag2 > shift*shift then
                    local scale = shift/math.sqrt(mag2)
                    sx,sz = sx*scale,sz*scale
                end
                layoutX,layoutZ = cx+sx,cz+sz
            end
        end
    end
    if not adaptive then fieldZoom = nil end
    local falling = mode == "Blizzard" and 24 or Config.SNOW_SPEED
    local speed = rain and (mode == "Drizzle" and 31 or mode == "Thunder" and 85 or 57) or falling
    local height = flies and 0 or petals and 29 or rain and 68 or 52
    local color = flies and gold or petals and blush or rain and COL_RAIN or COL_SNOW_CORE
    local tail,tailX,tailY,tailZ,rx,rz
    if rain then
        local length=Config.RAIN_LENGTH*size*1.42
        if not Config.distantTail or Config.distantTailLength~=length then
            Config.distantTail=rainDir*length
            Config.distantTailLength=length
        end
        tail=Config.distantTail
        tailX,tailY,tailZ,rx,rz=tail.X,tail.Y,tail.Z,rainDir.X,rainDir.Z
    end
    -- Rotate the ray-budget start index only at large zoom so outer slots
    -- cannot be starved by the denser inner band.
    local cursor = adaptive and (fieldCursor or 0) or 0
    if adaptive then fieldCursor = (cursor+rate) % count end
    for j = 1, count do
        local i = cursor == 0 and j or (j+cursor-1)%count+1
        local f = field[i]
        local far = i > innerCount
        local spread = adaptive and i > math.floor(innerCount*0.24)
        local outer = i%2 == 0 and middleLimit > mid*1.15
        local span = far and limit or (outer and middleLimit or mid)
        local sx, sz = cx, cz
        if spread then
            span = math.min(limit,math.max(start*2.2,fieldZoom*(far and 1.04 or 0.88)))
            sx,sz = layoutX,layoutZ
        end
        local fresh = not f or f.far ~= far
        local relocate = fresh
        if not fresh and (f.spread ~= spread or f.span ~= span or (spread and (math.abs((f.layoutX or cx)-sx)>span*.26 or math.abs((f.layoutZ or cz)-sz)>span*.26))) then
            -- Re-seed a world-space slot during its normal fade at the
            -- end of a fall, not while the particle is crossing the screen.
            local phase = f.phase + elapsed*f.rate*speed/height
            local u = phase-math.floor(phase)
            relocate = not f.ground or u < .06 or u > .94
        end
        if relocate then
            local k = spread and i or far and i or math.ceil(i / 2)
            local w = span*2
            local x = sx+w*((k*0.754877666+(i%2)*0.31)%1-0.5)
            local z = sz+w*((k*0.569840291+(i%2)*0.19)%1-0.5)
            f = { far=far, span=span, x=x, z=z, spread=spread,
                layoutX=sx,layoutZ=sz, layoutAt=not fresh and elapsed or nil,
                phase=(i*0.618034)%1, rate=0.78+0.44*((i*0.35425)%1),
                nextCheck=0, floorAt=0 }
            field[i]=f
        end
        local r = f.span
        local x, z = f.x, f.z
        local lx,lz = f.spread and (f.layoutX or cx) or cx, f.spread and (f.layoutZ or cz) or cz
        if f.spread and (math.abs(lx-cx)>limit*.65 or math.abs(lz-cz)>limit*.65) then
            lx,lz=cx,cz
        end
        if math.abs(x-lx)>r or math.abs(z-lz)>r then
            x = lx + (x-lx+r) % (2*r)-r
            z = lz + (z-lz+r) % (2*r)-r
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
                        local impact = Vector3.new(x + 0.5 * height * rx, f.ground + 0.04, z + 0.5 * height * rz)
                        local p, ok = project(impact)
                        local d = (impact - frameCamera).Magnitude
                        local radius = math.sqrt(Config.range2(impact.X, impact.Z))
                        if ok and radius < limit and f.nextCheck > 0 and not f.blocked and elapsed - f.nextCheck < 0.12 then
                            Config.drawDepth = Config.depthAt(impact)
                            local age = (u - 0.93) / 0.07
                            local r = math.max(4.5, (fast and focus or 600) * 0.9 / math.max(1, d)) * math.sqrt(age)
                            local col = COL_SPLASH
                            local x,y=p.X,p.Y
                            local prev=Vector2.new(x+Config.hexCos[0]*r,y+Config.hexSin[0]*r*0.28)
                            local alpha=0.9*(1-age)*math.min(1,(limit-radius)/(limit*0.15))
                            for k=1,6 do
                                local nextPoint=Vector2.new(x+Config.hexCos[k]*r,y+Config.hexSin[k]*r*0.28)
                                stroke(prev,nextPoint,col,1,alpha)
                                prev=nextPoint
                            end
                        end
                    end
                    if rain then
                        x = x + (u - 0.5) * height * rx
                        z = z + (u - 0.5) * height * rz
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
                            pos = pos or Vector3.new(x, y, z)
                            f.blocked = isOccluded(pos, camera)
                            if flies and Config.fireflyTrails and dist2 < 4096 then Config.markFlyTrail(f, pos) end
                            f.nextCheck = elapsed + (rain and 0.2 or flies and 0.52 or 0.37) + 0.1 * f.phase
                            budget = budget - 1
                        end
                        if f.nextCheck > 0 and not f.blocked and elapsed - f.nextCheck < 0.12 then
                            local dist = math.sqrt(dist2)
                            local radius = math.sqrt(radius2)
                            local edge = r - math.max(math.abs(f.x-lx), math.abs(f.z-lz))
                            local a = fade * math.min(1, edge / (0.09*r), (limit-radius)/(0.12*limit), (radius-start)/7)
                            if f.layoutAt then
                                local blend = (elapsed-f.layoutAt)*5
                                if blend >= 1 then f.layoutAt=nil else a=a*blend end
                            end
                            if a > 0.04 then
                                Config.drawDepth = Config.depthDelta(dx, dy, dz)
                                if rain then
                                    local b, ok
                                    if fast then b, ok = screenXYZ(dx + tailX, dy + tailY, dz + tailZ)
                                    else b, ok = Config.projectVisible(pos + tail) end
                                    if ok then
                                        local ux, uy = b.X - sc.X, b.Y - sc.Y
                                        local len2 = ux * ux + uy * uy
                                        local minLen = (mode == "Drizzle" and 3.2 or 6) * size
                                        if len2 > 0.0225 and len2 < minLen * minLen then
                                            local len = math.sqrt(len2)
                                            b = Vector2.new(sc.X + ux * minLen / len, sc.Y + uy * minLen / len)
                                        end
                                        stroke(sc, b, color, 1, a * 0.9, Config.drawDepth, Config.depthDelta(dx + tailX, dy + tailY, dz + tailZ))
                                    end
                                else
                                    local rad = size * math.clamp(1.9 - dist * 0.0025, 1.15, 1.75)
                                    if flies and Config.fireflyTrails and dist2 < 4096 then Config.paintFlyTrail(f, sc, x, y, z, rad, a, color) end
                                    if flies and high and a > 0.7 then dot(sc, rad * 2.8, honey, a * 0.2) end
                                    if petals then blossom(sc, rad * 2.3, t, a)
                                    elseif mode == "Blizzard" or mode == "Snow" then Config.snowCrystal(sc, rad, f.phase * PI3, a * 0.95)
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
    if Config.fireflyTrails then Config.switchFlyTrails(true) end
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
            pending.clear = not raycastVisible(frameCamera, P(rayX, rayY, rayZ), occlusionParams, pending.fireworkProbe)
            if pending.fireworkProbe then
                pending.ox,pending.oy,pending.oz=Config.cameraX,Config.cameraY,Config.cameraZ
                pending.sample=elapsed
            end
            pending.check = elapsed + delay
            nextCheck = elapsed + (quality == "Low" and 0.032 or 0.016)
        end
        pending = nil
    end
    local function locate(item, x, y, z, interval)
        if Config.range2(x, z) > Config.MAX_RENDER_DISTANCE ^ 2 then return end
        local dx, dy, dz = x - Config.cameraX, y - Config.cameraY, z - Config.cameraZ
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
        local screenX,screenY = p.X,p.Y
        local rightX, rightY = r * cos(lean), r * sin(lean)
        local fold = 0.66 + 0.62 * sin(beat) + 0.07 * sin(2 * beat + 0.3)
        fold = fold + (0.18 - fold) * glide
        local lag = (1 - glide) * 0.18 * cos(beat)
        local detailed = quality ~= "Low" and r >= 9
        local width, lift

        local function point(u, v)
            local x, y = u * width, v - u * lift
            return V(screenX + rightX * x - rightY * y, screenY + rightY * x + rightX * y)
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
        local cx, cz = Config.centerX, Config.centerZ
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
        local cx, cz = Config.centerX, Config.centerZ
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
                w = { x = Config.centerX + fx * dist - fz * offset, z = Config.centerZ + fz * dist + fx * offset,
                    y = base + randf(-0.65, 6.7), dx = dx, dz = dz, len = min(span * 1.4, randf(25, 39)),
                    u = w and -randf(0.12, 0.75) or (i - 1) * 0.27, rate = randf(0.46, 0.70), phase = randf(0, tau) }
                trails[i] = w
            end
            w.u = w.u + dt * w.rate * (1 + 0.52 * gustIntensity)
            if w.u > 0 and w.u < 1 then
                local s = (w.u - 0.5) * w.len
                local x, z = w.x + w.dx * s, w.z + w.dz * s
                if Config.range2(x, z) < span ^ 2 and clearView(w, x - Config.cameraX, w.y - Config.cameraY, z - Config.cameraZ, 0.36) then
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
    -- Silent decorative sky fireworks. Each shell is a fixed direction in
    -- world space; the current camera is used for projection and visibility.
    do
        local gold,cream,amber=rgb(255,198,98),rgb(255,249,212),rgb(238,149,61)
        local pink,roseCore,roseTail=rgb(255,111,157),rgb(255,216,228),rgb(219,68,137)
        local blue,ice,teal=rgb(103,218,255),rgb(224,250,255),rgb(63,151,231)
        local violet,lilac,purple=rgb(183,135,255),rgb(238,220,255),rgb(122,87,222)
        local palettes={{gold,cream,amber},{pink,roseCore,roseTail},{blue,ice,teal},{violet,lilac,purple}}
        Config.accents.Fireworks=palettes
        local shellList={}
        local untilNext,serial,lastQuality=0,0,nil
        local depth=6000
        local pi=math.pi
        function Config.resetFireworks()
            shellList={}
            untilNext=.08
            lastQuality=nil
        end
        local function screen(x,y,z)
            if not inFront(x,y,z) then return end
            if fast then return screenXYZ(x,y,z) end
            return Config.projectVisible(frameCamera+P(x,y,z))
        end
        local function visible(sample,x,y,z,interval)
            if sample.sample then
                local dx,dy,dz=Config.cameraX-sample.ox,Config.cameraY-sample.oy,Config.cameraZ-sample.oz
                if dx*dx+dy*dy+dz*dz>100 or elapsed-sample.sample>1.5 then
                    sample.clear,sample.sample,sample.check=nil,nil,0
                end
            end
            return clearView(sample,x,y,z,interval)
        end
        local function makeShell()
            if not viewX or not viewY then return end
            local fx,fz=forwardX,forwardZ
            if not fx then
                local a=randf(0,tau)
                fx,fz=cos(a),sin(a)
            end
            local pitch=math.asin(math.clamp(viewY,-1,1))
            local azLimit=min(.50,(tanX or 1)*.48)
            local angle=randf(-azLimit,azLimit)
            local hx,hz=fx*cos(angle)-fz*sin(angle),fz*cos(angle)+fx*sin(angle)
            local elevation=math.clamp(pitch+randf(.10,.21),.30,1.17)
            local ce,se=cos(elevation),sin(elevation)
            local bx,by,bz=hx*ce*depth,se*depth,hz*ce*depth
            if not inFront(bx,by,bz) then return end
            local rightX,rightZ=-hz,hx
            local upX,upY,upZ=-hx*se,ce,-hz*se
            serial=serial+1
            local willow=serial%3==0
            local launchStart=max(.015,elevation-randf(.27,.39))
            local shell={
                x=bx,y=by,z=bz,hx=hx,hz=hz,from=launchStart,to=elevation,age=0,
                raise=randf(.80,1.05),life=willow and 2.88 or 2.30,
                maxRadius=depth*randf(.238,.302),fall=depth*(willow and .145 or .085),
                palette=willow and palettes[1] or palettes[(serial-1)%#palettes+1],
                willow=willow,launch={fireworkProbe=true},center={fireworkProbe=true},sparks={}
            }
            local count=quality=="Low" and 18 or quality=="High" and 40 or 28
            local rot=randf(0,tau)
            for i=1,count do
                local h=2*(i-.5)/count-1
                local r=sqrt(max(0,1-h*h))
                local a=rot+i*2.399963+randf(-.10,.10)
                local x,y=r*cos(a),r*sin(a)
                local speed=randf(.82,1.15)
                shell.sparks[i]={
                    fireworkProbe=true,dx=(rightX*x+upX*y+hx*ce*h*.23)*speed,
                    dy=(upY*y+se*h*.23)*speed,dz=(rightZ*x+upZ*y+hz*ce*h*.23)*speed,
                    life=randf(.82,1),phase=randf(0,tau),bright=randf(.60,1),
                    long=willow and randf(.44,.63) or randf(.30,.44)
                }
            end
            shellList[#shellList+1]=shell
        end
        local function point(s,p,age)
            local u=math.clamp(age/s.life,0,1)
            local spread=s.maxRadius*(1-(1-u)^3.0)
            local fall=s.fall*u*u
            return s.x+p.dx*spread,s.y+p.dy*spread-fall,s.z+p.dz*spread
        end
        local function rise(s,f)
            f=math.clamp(f,0,1)
            local u=1-(1-f)^1.65
            local elevation=s.from+(s.to-s.from)*u
            local h=depth*cos(elevation)
            return s.hx*h,depth*sin(elevation),s.hz*h
        end
        local function launch(s,light)
            local f=s.age/s.raise
            local x,y,z=rise(s,f)
            local canDraw=visible(s.launch,x,y,z,.10)
            visible(s.center,s.x,s.y,s.z,.25)
            -- Warm up each independent spark's line of sight while the visible
            -- rising ember travels. Unchecked sparks remain hidden on burst.
            for _,p in ipairs(s.sparks)do
                local sx,sy,sz=point(s,p,.16)
                if inFront(sx,sy,sz) then visible(p,sx,sy,sz,.68) end
            end
            if not canDraw then return end
            local head,ok=screen(x,y,z)
            if not ok or not head then return end
            local prev,pd=head,Config.depthDelta(x,y,z)
            local a=min(1,f*8+.12,(1-f)*5+.25)*light
            for j=1,3 do
                local tx,ty,tz=rise(s,f-j*.062)
                local tail,on=screen(tx,ty,tz)
                if not on or not tail then break end
                local td=Config.depthDelta(tx,ty,tz)
                stroke(prev,tail,j==1 and cream or gold,j==1 and 2 or 1,a*(1-j*.22),pd,td)
                prev,pd=tail,td
            end
            Config.drawDepth=Config.depthDelta(x,y,z)
            dot(head,2.0,cream,a)
        end
        local function burst(s,age,light)
            local u=age/s.life
            local tint,core,tailColor=s.palette[1],s.palette[2],s.palette[3]
            if age<.16 and visible(s.center,s.x,s.y,s.z,.12) then
                local p,on=screen(s.x,s.y,s.z)
                if on and p then
                    Config.drawDepth=Config.depthDelta(s.x,s.y,s.z)
                    dot(p,2.7+age*7,core,light*(1-age/.16)*.78)
                end
            end
            for i,p in ipairs(s.sparks)do
                local pu=age/(s.life*p.life)
                if pu<1 then
                    local x,y,z=point(s,p,age)
                    if y>0 and inFront(x,y,z) and visible(p,x,y,z,.32) then
                        local head,on=screen(x,y,z)
                        if on and head then
                            local flicker=.81+.19*sin(elapsed*15+p.phase)
                            local a=light*p.bright*flicker*min(1,pu*9+.32,(1-pu)*3.2)
                            local d=Config.depthDelta(x,y,z)
                            local tailLen=p.long*(.70+.35*u)
                            local mx,my,mz=point(s,p,max(0,age-tailLen*.43))
                            local mid,midOn=screen(mx,my,mz)
                            if midOn and mid then
                                local md=Config.depthDelta(mx,my,mz)
                                stroke(head,mid,tint,quality=="Low" and 1 or 2,a*.98,d,md)
                                local tx,ty,tz=point(s,p,max(0,age-tailLen))
                                local tail,onTail=screen(tx,ty,tz)
                                if onTail and tail then
                                    stroke(mid,tail,tailColor,1,a*.58,md,Config.depthDelta(tx,ty,tz))
                                end
                            end
                            -- Small, crisp hot points; no full-screen glow or
                            -- layered blurry bitmap halos.
                            Config.drawDepth=d
                            if quality~="Low" or i%2==0 then
                                dot(head,(quality=="High" and 1.15 or .95)+.28*p.bright,core,min(1,a*1.18))
                            end
                        end
                    end
                end
            end
        end
        function Config.drawFireworks(dt)
            local light=Config.fireworkStrength or .78
            if light<=0 then return end
            if lastQuality~=quality then Config.resetFireworks();lastQuality=quality end
            untilNext=untilNext-dt
            if untilNext<=0 then
                if #shellList<2 then makeShell() end
                untilNext=(Config.fireworkInterval or 6)*randf(.85,1.15)
            end
            for i=#shellList,1,-1 do
                local s=shellList[i]
                s.age=s.age+dt
                if s.age<s.raise then launch(s,light)
                elseif s.age<s.raise+s.life then burst(s,s.age-s.raise,light)
                else table.remove(shellList,i)end
            end
        end
    end

    function Config.resetLayer(name)
        if name == "Butterflies" then bugs = {}
        elseif name == "Leaves" then leaves = {}
        elseif name == "Trails" then trails = {}
        elseif name == "Fireworks" then Config.resetFireworks()
        elseif name == "Twinkle" then field, nearby, lastX = {}, {}, nil end
    end
    local function windSweep()
        local w = Config.sweep
        if not w or gustElapsed < w.time then
            local fx, fz = forwardX or 0, forwardZ or -1
            local side = (-fz * gustDirX + fx * gustDirZ) >= 0 and 1 or -1
            local d = min(randf(13, 22), Config.MAX_RENDER_DISTANCE * 0.64)
            w = { x = Config.centerX + fx * d, y = Config.centerY + randf(-0.45, 3.25),
               z = Config.centerZ + fz * d, dx = -fz * side, dz = fx * side, d = d,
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
                if clearView(r, w.x + w.dx * shift - Config.cameraX, y - Config.cameraY, w.z + w.dz * shift - Config.cameraZ, 0.4) then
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
        if Config.Fireworks then Config.drawFireworks(dt) end
        checkOne()
    end
end
Config.initLayers()

Config.layerNames = { "Butterflies", "Leaves", "Trails", "Twinkle", "Fireworks" }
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
    if not v and Config.fireflyTrails then Config.switchFlyTrails(true) end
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
Config.setFlyTrails = bind("fireflyTrails", false, Config.switchFlyTrails)
Config.setFlyTrailGlow = bind("fireflyTrailGlow", 50, function(v) Config.fireflyTrailGlow = v / 50 end, nil, 0, 100)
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
        Config.layerActive = Config.Butterflies or Config.Leaves or Config.Trails or Config.Twinkle or Config.Fireworks
    end)
end
Config.setFireworkStrength = bind("fireworkStrength", 78, function(v) Config.fireworkStrength=v/100 end, nil, 0, 100)
Config.setFireworkInterval = bind("fireworkInterval", 6, function(v) Config.fireworkInterval=v end, nil, 3, 20)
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
Config.layerLabels = { Butterflies = "Butterflies", Leaves = "Autumn Leaves", Trails = "Wind Trails", Twinkle = "Twinkling Stars", Fireworks = "Fireworks" }
function Config.startPerfSample()
    if type(tick)~="function" then
        print("[Weather] Native timing is unavailable in this build.")
        return
    end
    if not Config.Enabled or (Config.Mode=="None" and not Config.stars and not Config.layerActive and not Config.GUST_ENABLED) then
        print("[Weather] Enable a weather effect before profiling.")
        return
    end
    Config.perfSample={endAt=tick()+3,frames=0,dt=0,setup=0,layers=0,base=0,distant=0,total=0,peak=0}
    print("[Weather] Profiling for 3 seconds; keep the same scene and settings.")
end
function Config.finishPerfFrame(p,t0,t1,t2,t3,dt)
    local t4=tick()
    p.frames=p.frames+1
    p.dt=p.dt+(dt or 0)
    p.setup=p.setup+t1-t0
    p.layers=p.layers+t2-t1
    p.base=p.base+t3-t2
    p.distant=p.distant+t4-t3
    local total=t4-t0
    p.total=p.total+total
    p.peak=math.max(p.peak,total)
    if t4>=p.endAt then
        local k=1000/p.frames
        print(string.format("[Weather] %d frames, event fps %.0f | avg script %.3f ms, peak %.3f ms | setup %.3f, layers %.3f, weather %.3f, distant %.3f ms",
            p.frames,p.dt>0 and p.frames/p.dt or 0,p.total*k,p.peak*1000,p.setup*k,p.layers*k,p.base*k,p.distant*k))
        Config.perfSample=nil
    end
end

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
        if mode == "Fireflies" and selected == "Fireflies" then
            types:Toggle("wt_firefly_trails", "Glowing firefly trails", saved.fireflyTrails, Config.setFlyTrails)
            types:SliderInt("wt_firefly_glow", "Trail glow (%)", 0, 100, saved.fireflyTrailGlow, Config.setFlyTrailGlow)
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
        row("Fireworks", nil, Config.layerLabels.Fireworks)
        types:SliderInt("wt_firework_strength", "Fireworks intensity (%)", 0, 100, saved.fireworkStrength, Config.setFireworkStrength)
        types:SliderInt("wt_firework_interval", "Seconds between fireworks", 3, 20, saved.fireworkInterval, Config.setFireworkInterval)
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
    scene:Button("Check weather occlusion", Config.occlusionInfo)
    scene:Button("Profile weather (3 seconds)", Config.startPerfSample)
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
        Config.perfSample=nil
        Config.resetWeatherClock()
        return
    end
    local idle = Config.Mode == "None" and not Config.stars and not Config.layerActive and not Config.GUST_ENABLED
    local idleChanged = Config.weatherIdle ~= idle
    if Config.Enabled and idle and not idleChanged then
        Config.perfSample=nil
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
        if Config.perfSample then
            Config.perfSample=nil
            print("[Weather] Profiling stopped: weather or camera inactive.")
        end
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
        if Config.Fireworks then Config.resetFireworks() end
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
    local perf=Config.perfSample
    local perfStart=perf and tick()
    local cf = camera.CFrame
    local fovOK, fov = pcall(readFov, camera)
    Config.frameCF, Config.frameViewport, Config.frameFov = cf, camera.ViewportSize, fovOK and fov or nil
    local camPos = cf.Position
    elapsed = elapsed + clampedDt
    frameCamera = camPos
    Config.cameraX,Config.cameraY,Config.cameraZ=camPos.X,camPos.Y,camPos.Z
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
    Config.centerX,Config.centerY,Config.centerZ=frameCenter.X,frameCenter.Y,frameCenter.Z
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

    local perfSetup=perf and tick()
    if Config.layerActive or gustActive then Config.layers(clampedDt) end
    local view = Config.stars and Config.frameViewport
    if Config.stars and view then Config.starfall(clampedDt, view) end
    local perfLayers=perf and tick()
    if Config.Mode == "None" then
        hideUnused(prevLines, prevCircles, prevTris)
        if perf then Config.finishPerfFrame(perf,perfStart,perfSetup,perfLayers,perfLayers,dt) end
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

    local perfBase=perf and tick()
    if Config.Mode ~= "Thunder" or Config.thunderRain then distantWeather(camera, camPos, clampedDt) end
    Config.weatherPaintAlpha = 1
    hideUnused(prevLines, prevCircles, prevTris)
    if perf then Config.finishPerfFrame(perf,perfStart,perfSetup,perfLayers,perfBase,dt) end
end)
