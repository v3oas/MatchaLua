local INVERT_ALPHA = false
local density, quality, landings = 1, "Balanced", true
local size, visibility = 1.10, 0.85
local function opacity(value)
    value = math.clamp(value * visibility,0,1)
    return INVERT_ALPHA and 1 - value or value
end

local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace  = game:GetService("Workspace")

local player = Players.LocalPlayer

if _G.WeatherCleanup then pcall(_G.WeatherCleanup) end

local Config = {
    Enabled = true,
    Mode    = "Rain",

    RAIN_COUNT       = 60,
    RAIN_RADIUS      = 60,
    RAIN_HEIGHT_MIN  = 30,
    RAIN_HEIGHT_MAX  = 120,
    RAIN_SPEED_MIN   = 45,
    RAIN_SPEED_MAX   = 75,
    RAIN_BASE_SPEED  = 60,
    RAIN_LENGTH      = 2,
    RAIN_ANGLE_X     = 1,
    RAIN_ANGLE_Z     = 3,

    SPLASH_DURATION  = 0.45,
    SPLASH_SIZE      = 1,
    SPLASH_SEGMENTS  = 6,

    SNOW_COUNT       = 150,
    SNOW_RADIUS      = 180,
    SNOW_SPEED       = 14.0,
    SNOW_HEIGHT_MIN  = 20,
    SNOW_HEIGHT_MAX  = 80,
    SNOW_DRIFT       = 0.4,

    THUNDER_COUNT_MULT          = 1.5,
    THUNDER_SPEED_MULT          = 1.5,
    THUNDER_BOLT_MIN_INTERVAL   = 3.5,
    THUNDER_BOLT_MAX_INTERVAL   = 7.5,
    THUNDER_BOLT_HEIGHT         = 145,
    THUNDER_BOLT_RADIUS         = 140,
    THUNDER_FLASH_ENABLED       = false,
    THUNDER_FLASH_DURATION      = 0.25,
    THUNDER_FLASH_MAX_ALPHA     = 0.11,

    GUST_ENABLED       = true,
    GUST_AFFECTS_COUNT = true,
    GUST_MIN_INTERVAL  = 8.0,
    GUST_MAX_INTERVAL  = 25.0,
    GUST_MIN_DURATION  = 2.0,
    GUST_MAX_DURATION  = 6.0,
    GUST_DIRECTION_X   = 15.0,
    GUST_DIRECTION_Z   = 15.0,
    GUST_SPEED_MULT    = 1.8,
    GUST_COUNT_MULT    = 1.5,
    GUST_FADE_DURATION = 1.0,

    FIREFLY_COUNT       = 30,
    FIREFLY_RADIUS = 26,

    MAX_RENDER_DISTANCE = 1000,
}


local OCCLUSION_INTERVAL = 0.055
local SNOW_OCCLUSION_INTERVAL = 0.19
local frameCenter, frameCamera
local elapsed, hidden = 0, false
local PI3 = math.pi / 3.0

local drops             = {}
local s_flakes          = {}
local fireflies         = {}
local activeBolts       = {}
local nextBoltTimer     = 0
local flashSquare       = nil
local flashAge          = -1
local lastCharacter     = nil
local cleanupConnection

local gustActive        = false
local gustTimer         = 0
local gustNextTimer     = 0
local gustElapsed       = 0
local gustIntensity     = 0
local gustDirX          = 0
local gustDirZ          = 0
local gustSpeedMul      = 1.0
local gustCountMul      = 1.0

local LinePool    = {}
local CirclePool  = {}
local TriPool     = {}
local activeLines   = 0
local activeCircles = 0
local activeTris    = 0

local paletteMap = {}
local lineStyle,circleStyle,triStyle={},{},{}
local function paint(item,style,color,alpha)
    color=paletteMap[color] or color
    if style.color~=color then
        item.Color=color
        style.color=color
    end
    local value=math.floor(opacity(alpha)*255+0.5)
    if style.alpha~=value then
        item.Transparency=value/255
        style.alpha=value
    end
    if not style.visible then
        item.Visible=true
        style.visible=true
    end
end

local function getLine()
    activeLines = activeLines + 1
    local l = LinePool[activeLines]
    if not l then
        l = Drawing.new("Line")
        LinePool[activeLines] = l
        lineStyle[activeLines]={}
    end
    return l
end

local function getCircle()
    activeCircles = activeCircles + 1
    local c = CirclePool[activeCircles]
    if not c then
        c = Drawing.new("Circle")
        c.NumSides = 12
        c.Filled=true
        c.Thickness=1
        circleStyle[activeCircles]={}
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
        triStyle[activeTris]={}
        TriPool[activeTris] = t
    end
    return t
end

local function hideUnused(prevLines, prevCircles, prevTris)
    for i = activeLines + 1, prevLines do
        if LinePool[i] then LinePool[i].Visible = false; lineStyle[i].visible=false end
    end
    for i = activeCircles + 1, prevCircles do
        if CirclePool[i] then CirclePool[i].Visible = false; circleStyle[i].visible=false end
    end
    for i = activeTris + 1, prevTris do
        if TriPool[i] then TriPool[i].Visible = false; triStyle[i].visible=false end
    end
end

local saveOnCleanup
_G.WeatherCleanup = function()
    if saveOnCleanup then saveOnCleanup() end
    pcall(function()
        if cleanupConnection then cleanupConnection:Disconnect() end
    end)
    pcall(function() UI.RemoveTab("Weather") end)
    for _, l in ipairs(LinePool)   do pcall(function() l:Remove() end) end
    for _, c in ipairs(CirclePool) do pcall(function() c:Remove() end) end
    for _, t in ipairs(TriPool)    do pcall(function() t:Remove() end) end
    for _, d in ipairs(drops) do
        if d.Line then pcall(function() d.Line:Remove() end) end
    end
    if flashSquare then pcall(function() flashSquare:Remove() end) end
    LinePool    = {}
    CirclePool  = {}
    TriPool     = {}
    drops       = {}
    s_flakes    = {}
    fireflies   = {}
    activeBolts = {}
    flashSquare = nil
    flashAge    = -1
    gustActive  = false
    gustTimer   = 0
    gustNextTimer = 0
    gustElapsed   = 0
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

local root,rootChar,rootAt=nil,nil,0
local function getPlayerPos(char)
    if not char then root=nil; return frameCamera end
    if char~=rootChar or not root or elapsed>=rootAt then
        rootChar,rootAt=char,elapsed+0.35
        root=char:FindFirstChild("HumanoidRootPart")
            or char:FindFirstChild("Torso") or char:FindFirstChild("UpperTorso")
    end
    if root then
        local pos=root.Position
        if typeof(pos)=="Vector3" then return pos end
        root=nil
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
    if not hit or isHitVisible(hit) or (params==occlusionParams and hit.Instance.CanCollide) then return hit end
    local finish = origin + direction
    local step = direction.Unit * 0.05
    for i = 2, 16 do
        if (finish - hit.Position).Magnitude <= 0.06 then return nil end
        local start = hit.Position + step
        hit = Workspace:Raycast(start, finish - start, params)
        if not hit or isHitVisible(hit) or (params==occlusionParams and hit.Instance.CanCollide) then return hit end
    end
    if params==occlusionParams then return hit end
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
    local mag       = direction.Magnitude
    if mag <= 0 then return false end

    local hit = raycastVisible(origin, direction, occlusionParams)
    if not hit then return false end

    return (hit.Position - origin).Magnitude < mag - 0.015
end

-- Cache only blocked directions across drops. A clear sample never clears a neighbour.
do
    local cells,epoch={},0
    local eye,roofEye,roofAt=nil,nil,0
    local covered=false
    function Config.underCover()
        if not eye or (frameCamera-eye).Magnitude>0.6 then
            epoch=epoch+1
            eye=frameCamera
        end
        if elapsed>=roofAt or not roofEye or (frameCamera-roofEye).Magnitude>1 then
            roofEye,roofAt=frameCamera,elapsed+0.12
            local hit=Workspace:Raycast(frameCamera,Vector3.new(0,100,0),occlusionParams)
            covered=hit and isHitVisible(hit) and hit.Normal.Y < -0.35
        end
        return covered
    end

    local function hiddenPoint(pos,margin)
        local delta=pos-frameCamera
        local d=delta.Magnitude
        if d<0.05 then return true end
        local k=14/d
        local key=math.floor(delta.X*k)*1024+math.floor(delta.Y*k)*32+math.floor(delta.Z*k)
        local cell=cells[key]
        if cell and cell.epoch==epoch and cell.untilTime>elapsed and d+margin>=cell.depth then
            return true
        end
        -- Extend beyond the target to catch streaks embedded in the surface.
        local hit=Workspace:Raycast(frameCamera,delta*(1+margin/d),occlusionParams)
        if not hit then return false end
        local depth=(hit.Position-frameCamera).Magnitude
        if depth>d+margin then return false end
        if math.abs(hit.Normal.Y)<0.65 then
            cell=cell or {}
            cells[key]=cell
            cell.epoch,cell.untilTime,cell.depth=epoch,elapsed+0.11,depth
        end
        return true
    end

    function Config.rainBlocked(item,top,bottom,camera)
        if item.sightUntil and elapsed<item.sightUntil and item.eyeEpoch==epoch and
           (item.hiddenByWall or (top-item.sample).Magnitude<2.6) then
            return item.hiddenByWall
        end
        item.eyeEpoch,item.sample=epoch,top
        item.hiddenByWall=hiddenPoint(bottom,0.025) or hiddenPoint(top,0.12)
        item.sightUntil=elapsed+(item.hiddenByWall and 0.10 or OCCLUSION_INTERVAL)
        return item.hiddenByWall
    end

    function Config.impactBlocked(item,pos,camera)
        if not item.impactUntil or elapsed>=item.impactUntil or item.impactEpoch~=epoch or
           (pos-item.impactPoint).Magnitude>0.1 then
            item.impactEpoch,item.impactPoint=epoch,pos
            item.impactHidden=hiddenPoint(pos,0)
            item.impactUntil=elapsed+0.08
        end
        return item.impactHidden
    end
end

local COL_SNOW_ARM  = Color3.fromRGB(200, 220, 255)
local COL_SNOW_CORE = Color3.fromRGB(255, 255, 255)
local COL_SNOW_LAND = Color3.fromRGB(210, 228, 255)
local COL_RAIN      = Color3.fromRGB(161, 199, 232)
local COL_SPLASH    = Color3.fromRGB(199, 227, 255)
local COL_BOLT_CORE = Color3.fromRGB(255, 255, 255)
local COL_FIREFLY_CORE = Color3.fromRGB(255, 255, 200)

local function stroke(a,b,color,width,alpha)
    local l = getLine()
    local st=lineStyle[activeLines]
    l.From,l.To=a,b
    if st.width~=width then l.Thickness=width; st.width=width end
    paint(l,st,color,alpha)
end

local function dot(pos,r,color,alpha)
    local c=getCircle()
    local st=circleStyle[activeCircles]
    local radius=math.max(0.7,math.floor(r*16+0.5)/16)
    c.Position=pos
    if st.radius~=radius then c.Radius=radius; st.radius=radius end
    paint(c,st,color,alpha)
end

local rose = Color3.fromRGB(255,141,184)
local blush = Color3.fromRGB(255,214,228)
local pollen = Color3.fromRGB(255,218,130)
local function blossom(sc,r,spin,alpha)
    -- Small blossoms use five colored dots to preserve their silhouette.
    if r<5 or quality=="Low" then
        for i=0,4 do
            local a=spin+i*math.pi*0.4
            dot(Vector2.new(sc.X+math.cos(a)*r*0.58,sc.Y+math.sin(a)*r*0.58),r*0.36, i%2==0 and rose or blush,alpha)
        end
        dot(sc,r*0.2,pollen,alpha)
        return
    end
    -- Five petals with a warm center.
    for i=0,4 do
        local a=spin+i*math.pi*0.4
        local x,y=math.cos(a)*r,math.sin(a)*r
        local cx,cy=sc.X,sc.Y
        local root=Vector2.new(cx+x*0.12,cy+y*0.12)
        local left=Vector2.new(cx+x*0.65-y*0.32,cy+y*0.65+x*0.32)
        local right=Vector2.new(cx+x*0.65+y*0.32,cy+y*0.65-x*0.32)
        local tip=Vector2.new(cx+x*0.94,cy+y*0.94)
        local capL=Vector2.new(cx+x*0.94-y*0.15,cy+y*0.94+x*0.15)
        local capR=Vector2.new(cx+x*0.94+y*0.15,cy+y*0.94-x*0.15)
        local notch=Vector2.new(cx+x*0.91,cy+y*0.91)
        local t=getTri()
        t.PointA,t.PointB,t.PointC=root,left,capL
        paint(t,triStyle[activeTris],rose,alpha)
        t=getTri()
        t.PointA,t.PointB,t.PointC=root,capL,notch
        paint(t,triStyle[activeTris],rose,alpha)
        t=getTri()
        t.PointA,t.PointB,t.PointC=root,notch,capR
        paint(t,triStyle[activeTris],blush,alpha)
        t=getTri()
        t.PointA,t.PointB,t.PointC=root,capR,right
        paint(t,triStyle[activeTris],blush,alpha)
    end
    dot(sc,math.max(1,r*0.18),pollen,alpha)
end

-- Preserve a saved selection from earlier versions.
local function settleMark(sc,r,age,flower)
    local a=math.max(0,math.min(1,age))
    if flower then
        blossom(sc,math.max(2,r*1.7),a*0.15,0.95*(1-a))
        return
    end
    local w=math.max(2.4,r*(1.2+a*0.6))
    local h=math.max(0.85,w*0.26)
    local tint=COL_SNOW_LAND
    for i=0,5 do
        local t=i*math.pi/3
        local u=(i+1)*math.pi/3
        stroke(Vector2.new(sc.X+math.cos(t)*w,sc.Y+math.sin(t)*h),
            Vector2.new(sc.X+math.cos(u)*w,sc.Y+math.sin(u)*h),tint,1,0.72*(1-a))
    end
    dot(sc,math.max(1,r*0.45),COL_SNOW_CORE,0.85*(1-a))
end

local function drawSnowflakeShape(cx, cy, r, angle, alpha)

    for i = 0, 2 do
        local a = angle + i * PI3
        local ca, sa = math.cos(a), math.sin(a)
        stroke(Vector2.new(cx-ca*r,cy-sa*r),Vector2.new(cx+ca*r,cy+sa*r),COL_SNOW_ARM,1,alpha*0.86)
    end

    if r > 6 and quality=="High" then
        local bl = r * 0.42
        for i = 0, 5 do
            local a = angle + i * PI3
            local ca, sa = math.cos(a), math.sin(a)
            local bx = cx + ca * r * 0.55
            local by = cy + sa * r * 0.55

            for b = -1, 1, 2 do
                local ba = a + b * PI3
                stroke(Vector2.new(bx,by),Vector2.new(bx+math.cos(ba)*bl,by+math.sin(ba)*bl),COL_SNOW_ARM,1,alpha*0.86)
            end
        end
    end

    dot(Vector2.new(cx,cy),math.max(1,r*0.22),COL_SNOW_CORE,alpha)
end

local function snowy()
    return Config.Mode == "Snow" or Config.Mode == "Blizzard" or Config.Mode == "Blossoms"
end

local function tune()
    local mode = Config.Mode
    local fine, storm, petals = mode=="Drizzle", mode=="Blizzard", mode=="Blossoms"
    local factor = density * (quality=="Low" and 0.65 or 0.94)
    Config.RAIN_COUNT = math.floor(factor * (fine and 44 or 60))
    Config.RAIN_RADIUS = fine and 34 or 48
    Config.RAIN_LENGTH = fine and 1.45 or 3.1
    Config.RAIN_SPEED_MIN = fine and 25 or 45
    Config.RAIN_SPEED_MAX = fine and 39 or 75
    Config.RAIN_HEIGHT_MIN = fine and 10 or 16
    Config.RAIN_HEIGHT_MAX = fine and 32 or 58
    Config.SPLASH_SIZE = fine and 0.36 or 0.68
    Config.SPLASH_DURATION = fine and 0.23 or 0.34
    Config.SPLASH_SEGMENTS = quality=="High" and 16 or 10
    Config.SNOW_COUNT = math.floor(factor * (petals and 76 or storm and 185 or 130))
    Config.SNOW_RADIUS = petals and 34 or storm and 54 or 55
    Config.SNOW_SPEED = petals and 5 or storm and 24 or 12
    Config.SNOW_HEIGHT_MIN = petals and 7 or 14
    Config.SNOW_HEIGHT_MAX = petals and 21 or 38
    Config.SNOW_DRIFT = petals and 1.6 or storm and 3 or 0.85
    Config.FIREFLY_COUNT = math.max(20,math.floor(36 * factor))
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
            local fadeInFrac  = math.min(1.0, gustElapsed / fade)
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

local tanX,tanY,fovAt,fovCamera=nil,nil,0,nil
local function readFov(camera) return camera.FieldOfView end
local function updateBounds(camera)
    if elapsed<fovAt and camera==fovCamera then return end
    fovCamera,fovAt=camera,elapsed+0.2
    local ok,degrees=pcall(readFov,camera)
    local view=camera.ViewportSize
    tanX=nil
    if ok and type(degrees)=="number" and degrees>0 and degrees<175 and view and view.Y>0 then
        tanY=math.tan(math.rad(degrees)*0.5)*1.09
        tanX=tanY*view.X/view.Y
    end
end
local fast,px,py,pz,hx,hy,focus,upX,upY,upZ
local function prepareProjection(cam)
    fast=false
    if not tanX or not forwardX then return end
    local view=cam.ViewportSize
    if not view or view.Y<=0 or view.X<=0 then return end
    px,py,pz=frameCamera.X,frameCamera.Y,frameCamera.Z
    hx,hy=view.X*0.5,view.Y*0.5
    focus=hy*1.09/tanY
    upX,upY,upZ=-forwardX*viewY,forwardX*viewX+forwardZ*viewZ,-forwardZ*viewY
    local offset=hy*0.55
    local probe=frameCamera+Vector3.new(viewX-forwardZ*offset/focus,viewY,viewZ+forwardX*offset/focus)*24
    local sc,ok=WorldToScreen(probe)
    fast=ok and sc and math.abs(sc.X-hx-offset)<0.8 and math.abs(sc.Y-hy)<0.8
end

local function screenXYZ(x,y,z)
    local depth=x*viewX+y*viewY+z*viewZ
    if depth<=0.05 then return nil,false end
    local k=focus/depth
    local u=(z*forwardX-x*forwardZ)*k
    local v=(x*upX+y*upY+z*upZ)*k
    if math.abs(u)>hx or math.abs(v)>hy then return nil,false end
    return Vector2.new(hx+u,hy-v),true
end

local function project(p)
    if not fast then return WorldToScreen(p) end
    return screenXYZ(p.X-px,p.Y-py,p.Z-pz)
end

local function inFront(dx,dy,dz)
    if not viewX then return true end
    local depth=dx*viewX+dy*viewY+dz*viewZ
    if depth<=0 then return false end
    if not forwardX then return true end
    if not fast or not tanX then return math.abs(dx*forwardZ-dz*forwardX)<depth*5 end
    if math.abs(dx*forwardZ-dz*forwardX)>depth*tanX then return false end
    local along=dx*forwardX+dz*forwardZ
    return math.abs(dy*(viewX*forwardX+viewZ*forwardZ)-along*viewY)<=depth*tanY
end
-- The player owns the weather field. Camera distance only affects projection and detail.
function Config.range2(x,z)
    local dx,dz=x-frameCenter.X,z-frameCenter.Z
    return dx*dx+dz*dz
end
local function scatter(p,radius)
    local center=frameCenter
    local r=math.min(radius,math.max(8,Config.MAX_RENDER_DISTANCE*0.8))
    local width=2*r
    if not p.homeX or p.span~=r then
        p.span=r
        p.homeX=center.X+width*((p.slot*0.754877666)%1-0.5)
        p.homeZ=center.Z+width*((p.slot*0.569840291)%1-0.5)
    end
    local dx=(p.homeX-center.X+r)%width-r
    local dz=(p.homeZ-center.Z+r)%width-r
    p.homeX,p.homeZ=center.X+dx,center.Z+dz
    p.originY=center.Y
    local jitter=r*0.105
    return p.homeX+randf(-jitter,jitter),p.homeZ+randf(-jitter,jitter)
end

local recycleBudget=0
local function outside(p,radius)
    if not frameCenter then return false end
    local r=math.min(radius,math.max(8,Config.MAX_RENDER_DISTANCE*0.8))
    return p.span~=r or math.abs(p.homeX-frameCenter.X)>r
        or math.abs(p.homeZ-frameCenter.Z)>r
        or math.abs(p.originY-frameCenter.Y)>65
end

local function createFlake(i) return {slot=i} end

local function spawnFlake(f,seed)
    local center = frameCenter
    if not center then return end
    local x,z=scatter(f,Config.SNOW_RADIUS)
    if Config.Mode=="Blizzard" then x = x - 12 end

    local ground  = getGround(x, z, center.Y)
    local groundY = ground and ground.Position.Y or center.Y

    local h=randf(Config.SNOW_HEIGHT_MIN,Config.SNOW_HEIGHT_MAX)
    if seed then h=1+h*((f.slot*0.618034)%1) end
    f.Position=Vector3.new(x,groundY+h,z)
    f.floorLimit=groundY-8

    f.SpeedMul      = randf(0.7, 1.3)
    f.DriftX        = randf(-Config.SNOW_DRIFT, Config.SNOW_DRIFT)
    f.DriftZ        = randf(-Config.SNOW_DRIFT, Config.SNOW_DRIFT)
    f.Spin          = randf(0, math.pi * 2)
    f.SpinVel       = randf(0.8, 2.8) * (math.random() > 0.5 and 1 or -1)
    f.Size          = randf(0.14, 0.40)
    f.Landed        = false
    f.LandTimer     = 0
    f.LandDuration  = 0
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
    local fadeLimit = math.max(Config.SNOW_RADIUS * 1.45, Config.MAX_RENDER_DISTANCE*0.72)^2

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
        if not f.Position or outside(f,Config.SNOW_RADIUS) then
            if recycleBudget>0 then
                recycleBudget=recycleBudget-1
                spawnFlake(f,true)
            end
        else

            if not f.Landed then
                local fallSpeed = Config.SNOW_SPEED * f.SpeedMul * snowSpeedMul
                local wind = Config.Mode=="Blizzard" and 14 or Config.Mode=="Blossoms" and 2 or 0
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
                    f.LandDuration = landings and randf(0.42,0.82) or 0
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
            local distSqr = dx*dx + dy*dy + dz*dz

            local radial2=Config.range2(f.Position.X,f.Position.Z)
            if radial2 <= maxRenderSqr and radial2 < fadeLimit and inFront(dx,dy,dz) then
                local sc, onScreen = projectParticle(f)
                if onScreen then
                    if canSee(f, f.Position, camera) then
                        local dist = math.sqrt(distSqr)
                        local screen_r = size * math.clamp(f.Size * 185 / (dist + 4), 1.9, 6)
                        local alpha = math.min(1,(1 - radial2 / fadeLimit) * 1.45)
                        if alpha > 1.0 then alpha = 1.0 end

                        local petals = Config.Mode == "Blossoms"
                        if f.Landed then
                            local life = f.LandTimer / math.max(f.LandDuration,0.001)
                            local settle = 1 - life
                            alpha = alpha * life * life
                            screen_r = screen_r * (0.6 + 0.4 * life)
                            if alpha>0.025 then
                                settleMark(sc,screen_r,settle,petals)
                            end
                        elseif alpha >= 0.02 then
                            if petals then
                                blossom(sc,math.clamp(screen_r*2.5,1.5,10),f.Spin,alpha)
                            elseif screen_r > 4.2 and quality~="Low" then
                                drawSnowflakeShape(sc.X,sc.Y,math.min(8,screen_r),f.Spin,alpha)
                            else
                                dot(sc,screen_r,COL_SNOW_CORE,alpha*0.89)
                            end
                        end
                    end
                end
            end
        end
    end
end

local rainDir
local function spawnPosition(drop,seed)
    local center = frameCenter
    if not center then return end

    local dyAbs = math.max(0.01,math.abs(rainDir.Y))

    local targetX,targetZ=scatter(drop,Config.RAIN_RADIUS)

    local spawnH = randf(Config.RAIN_HEIGHT_MIN, Config.RAIN_HEIGHT_MAX)

    if seed then spawnH=1+spawnH*((drop.slot*0.618034)%1) end
    local offsetDist = spawnH / dyAbs
    local spawnX = targetX - rainDir.X * offsetDist
    local spawnZ = targetZ - rainDir.Z * offsetDist

    local ground  = getGround(spawnX, spawnZ, center.Y)
    local groundY = ground and ground.Position.Y or center.Y

    drop.floorLimit=groundY-8
    return Vector3.new(spawnX, groundY + spawnH, spawnZ)
end

local function createDrop(i)
    local line = Drawing.new("Line")
    line.Color        = paletteMap[COL_RAIN] or COL_RAIN
    local strength = randf(0.77,1)
    line.Transparency = opacity(strength)
    line.Thickness    = 1
    line.Visible      = false

    local drop = {slot=i,

        Line          = line,
        Strength      = strength,

        SpeedMul      = randf(Config.RAIN_SPEED_MIN, Config.RAIN_SPEED_MAX) / Config.RAIN_BASE_SPEED,
        SplashAge     = -1,
        SplashPosition = nil,
        SplashNormal   = nil,
        CachedOccluded  = false,

        Showing = false,
    }
    drop.Position=spawnPosition(drop,true)
    return drop
end

local function respawn(drop,seed)
    drop.ProbeLeft, drop.Impact, drop.sightUntil = nil, nil, nil
    drop.Position = spawnPosition(drop,seed)

    drop.SpeedMul = randf(Config.RAIN_SPEED_MIN, Config.RAIN_SPEED_MAX) / Config.RAIN_BASE_SPEED
end

local function startSplash(drop, hit)
    if not landings then return end
    if hit.Normal.Y < 0.5 then return end

    drop.SplashPosition = hit.Position + hit.Normal * 0.02
    drop.SplashNormal   = hit.Normal
    drop.SplashAge      = 0
    drop.impactUntil = nil
    drop.Right = nil
end

local splashBudget = 0
local points,rings={},{}
local function updateSplash(drop, dt, camera)
    if drop.SplashAge < 0 then return end

    drop.SplashAge = drop.SplashAge + dt
    local alpha = drop.SplashAge / Config.SPLASH_DURATION

    if alpha >= 1 then
        drop.SplashAge = -1
        return
    end

    if not landings or splashBudget<=0 then return end
    local center = drop.SplashPosition
    local diff = center - frameCamera
    if not inFront(diff.X,diff.Y,diff.Z) then return end
    local dist = diff.Magnitude
    local reach=Config.MAX_RENDER_DISTANCE
    local radial=math.sqrt(Config.range2(center.X,center.Z))
    if radial>=reach then return end
    local centerScreen, centerVisible = project(center)
    if not centerVisible then return end
    if Config.impactBlocked(drop,center,camera) then return end
    splashBudget = splashBudget - 1
    local fade = (1-alpha)^1.35 * math.min(1,(reach-radial)/math.max(12,reach*0.22))
    if fade<0.04 then return end
    local radius=Config.SPLASH_SIZE*size*(1-(1-alpha)^2)*2.1
    local pixels=radius*(fast and focus or 600)/math.max(0.1,dist)
    if quality=="Low" then
        dot(centerScreen,size*(1.65-alpha*0.5),COL_SPLASH,fade*0.85)
        return
    end
    if not drop.Right then
        local normal = drop.SplashNormal
        drop.Right = normal:Cross(Vector3.new(1,0,0)).Unit
        drop.Forward = normal:Cross(drop.Right).Unit
        drop.Phase = randf(0,6.283)
    end
    local visibleRadius=math.max(radius,dist*4.2/(fast and focus or 600))
    local right, forward = drop.Right * visibleRadius, drop.Forward * visibleRadius
    if dist < 100 and alpha < 0.58 and Config.Mode~="Drizzle" then
        local u = alpha / 0.58
        local lateral = right*math.cos(drop.Phase) + forward*math.sin(drop.Phase)
        for side=-1,1,2 do
            local pos = center + lateral*side + drop.SplashNormal*((1+side*0.24)*u*(1-u))
            local p,ok = project(pos)
            if ok then dot(p,1.3,COL_SNOW_CORE,(1-u)*0.8) end
        end
    end
    local segments=math.min(Config.SPLASH_SEGMENTS,pixels<7 and 6 or pixels<15 and 10 or 16)
    local ring=rings[segments]
    if not ring then
        ring={{},{}}
        rings[segments]=ring
        for i=1,segments do
            local angle=i*math.pi*2/segments
            ring[1][i],ring[2][i]=math.cos(angle),math.sin(angle)
        end
    end
    local cosRing,sinRing=ring[1],ring[2]

    local a,av = project(center+right)
    local b,bv = project(center+forward)
    if dist>8 and av and bv then
        local x,y=centerScreen.X,centerScreen.Y
        local rx,ry=a.X-x,a.Y-y
        local fx,fy=b.X-x,b.Y-y
        local major=math.max(rx*rx+ry*ry,fx*fx+fy*fy)
        if major>0 and math.abs(rx*fy-ry*fx)^2<major*0.64 then
            if fx*fx+fy*fy>rx*rx+ry*ry then rx,ry,fx,fy=fx,fy,rx,ry end
            local k=math.sqrt((rx*rx+ry*ry+fx*fx+fy*fy)/major)
            stroke(Vector2.new(x-rx*k,y-ry*k),Vector2.new(x+rx*k,y+ry*k),COL_SPLASH,1,fade*0.68)
            return
        end
        for i=1,segments do
            local c,s=cosRing[i],sinRing[i]
            points[i]=Vector2.new(x+rx*c+fx*s,y+ry*c+fy*s)
        end
    else
        for i=1,segments do
            local sp,v=project(center+right*cosRing[i]+forward*sinRing[i])
            points[i]=v and sp or nil
        end
    end

    for i=1,segments do
        local a,b = points[i],points[i%segments+1]
        if a and b then stroke(a,b,COL_SPLASH,1,fade*0.95) end
    end
end

local ensureDropsCount
local function tickRain(dt, camPos, camera, target)
    splashBudget = quality=="High" and 18 or 10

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
    local maxRenderSqr = Config.MAX_RENDER_DISTANCE * Config.MAX_RENDER_DISTANCE

    for _, drop in ipairs(drops) do
        local show = false
        if not drop.Position or outside(drop,Config.RAIN_RADIUS) then
            if frameCenter and recycleBudget>0 then
                recycleBudget=recycleBudget-1
                respawn(drop,true)
            end
        else
            local movement = rainDir * (Config.RAIN_BASE_SPEED * drop.SpeedMul * speedMul * dt)
            local hit = advance(drop, movement, dt, 0.29)
            if hit or drop.Position.Y <= drop.floorLimit then
                if hit then startSplash(drop, hit) end
                respawn(drop)
            else
                local top = drop.Position
                local dx, dy, dz = top.X - camPos.X, top.Y - camPos.Y, top.Z - camPos.Z
                if inFront(dx,dy,dz) and Config.range2(top.X,top.Z) <= maxRenderSqr then
                    local a, visible = project(top)
                    if visible then
                        local bottom = top + rainOffset
                        if drop.Impact and bottom.Y < drop.Impact.Position.Y then bottom = drop.Impact.Position end
                        local b, inView = project(bottom)
                        if inView then
                            local sx,sy=b.X-a.X,b.Y-a.Y
                            local length=math.sqrt(sx*sx+sy*sy)
                            local minimum=(Config.Mode=="Drizzle" and 3.2 or 6.5)*size
                            if length<minimum and not drop.Impact and length>0.15 then
                                local k=math.min(2.5,minimum/length)
                                b=Vector2.new(a.X+sx*k,a.Y+sy*k)
                            end
                            if not Config.rainBlocked(drop,top,bottom,camera) then
                                if drop.LastSize~=size or drop.LastVisibility~=visibility then
                                    drop.Line.Thickness = math.max(1,math.floor(size * (Config.Mode=="Drizzle" and 1.1 or 1.6)+0.5))
                                    drop.Line.Transparency = opacity(drop.Strength)
                                    drop.LastSize, drop.LastVisibility = size, visibility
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

local corona = Color3.fromRGB(106,143,255)
local filament = Color3.fromRGB(187,215,255)
local function channel(a,b,depth,bend,offset)
    local path = {a, offset=offset, blocked={}, refresh=0}
    local function split(p,q,n,r)
        if n==0 then path[#path+1]=q return end
        local m = (p+q)*0.5 + Vector3.new(randf(-r,r),0,randf(-r,r))
        split(p,m,n-1,r*0.55)
        split(m,q,n-1,r*0.55)
    end
    split(a,b,depth,bend)
    return path
end

local function spawnBolt(playerPos)
    local angle = randf(0,math.pi*2)
    local dx,dz = math.cos(angle),math.sin(angle)
    local look = Workspace.CurrentCamera.CFrame.LookVector
    if look then
        local len = math.sqrt(look.X^2+look.Z^2)
        if len>0.1 then
            local yaw = randf(-0.56,0.56)
            dx = (look.X*math.cos(yaw)-look.Z*math.sin(yaw))/len
            dz = (look.Z*math.cos(yaw)+look.X*math.sin(yaw))/len
        end
    end
    local distance = randf(80,Config.THUNDER_BOLT_RADIUS)
    local x,z = playerPos.X+dx*distance, playerPos.Z+dz*distance
    local ground = getGround(x,z,playerPos.Y)
    local foot = ground and ground.Position or Vector3.new(x,playerPos.Y,z)

    if Config.range2(foot.X,foot.Z) > Config.MAX_RENDER_DISTANCE^2 then return nil end
    local top = foot + Vector3.new(randf(-28,28),Config.THUNDER_BOLT_HEIGHT,randf(-28,28))
    local main = channel(top,foot,quality=="Low" and 4 or 5,22,0)
    local paths = {main}
    local forks = quality=="High" and 5 or quality=="Low" and 1 or 3
    for i=1,forks do
        local idx = math.random(math.floor(#main*0.42),math.floor(#main*0.91))
        local root = main[idx]
        local reach = randf(10,28) * (i%2==0 and -1 or 1)
        local tip = root + Vector3.new(-dz*reach,-randf(9,36),dx*reach)
        if tip.Y<foot.Y+2 then tip=Vector3.new(tip.X,foot.Y+2,tip.Z) end
        paths[#paths+1] = channel(root,tip,3,4.5,(idx-1)/(#main-1))
    end
    return {paths=paths,age=0,foot=foot}
end

local function drawBolt(bolt,dt,camera)
    if Config.range2(bolt.foot.X,bolt.foot.Z) > Config.MAX_RENDER_DISTANCE^2 then return false end
    bolt.age = bolt.age + dt
    local age = bolt.age
    local fadeSeconds=Config.LIGHTNING_FADE_MS/1000
    if age>=0.055+fadeSeconds then return false end
    local light = (1-math.max(0,age-0.055)/fadeSeconds)^2
    for j,path in ipairs(bolt.paths) do
        local main = j==1
        local growth = math.clamp((age-path.offset*0.055)/(main and 0.055 or 0.075),0,1)
        local refresh = elapsed>=path.refresh
        if refresh then path.refresh = elapsed+0.09 end
        local prev,ok = project(path[1])
        for i=2,1+math.floor(growth*(#path-1)) do
            local cur,visible = project(path[i])
            if visible and ok then
                if refresh or path.blocked[i]==nil then
                    path.blocked[i] = isOccluded((path[i]+path[i-1])*0.5,camera)
                end
                if not path.blocked[i] then
                    local t = (i-1)/(#path-1)
                    local a = light * (main and 1 or (1-t*0.86)*0.74)
                    if main and quality~="Low" then stroke(prev,cur,corona,math.floor(9*size+0.5),a*0.23) end
                    if main or quality=="High" then stroke(prev,cur,filament,main and 5 or 2,a*0.55) end
                    stroke(prev,cur,COL_BOLT_CORE,main and math.max(2,math.floor(2.5*size+0.5)) or 1,a)
                end
            end
            prev,ok = cur,visible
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
    flashSquare.Size       = viewportSize
    flashSquare.Position   = Vector2.new(0, 0)
    flashSquare.Transparency = opacity(alpha)
    flashSquare.Visible    = true
end

local function tickThunder(dt, camPos, camera, target)

    tickRain(dt, camPos, camera, target)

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

local honey = Color3.fromRGB(255,183,56)
local lime = Color3.fromRGB(197,255,104)
local gold = Color3.fromRGB(255,226,109)
local flyAnchor
local flyBaseY, flyTargetY, nextFloorCheck
local floorRay = Vector3.new(0,-96,0)

local function flightLevel(center,dt)
    if not flyAnchor then
        flyAnchor=center
        nextFloorCheck=0
        flyBaseY,flyTargetY=nil,nil
    end
    if elapsed>=nextFloorCheck then
        nextFloorCheck=elapsed+0.2
        local floor=raycastVisible(center,floorRay,groundParams)
        if floor then
            flyTargetY=floor.Position.Y+3
        elseif not flyTargetY or math.abs(center.Y-flyTargetY)>96 then
            flyTargetY=center.Y
        end
        if not flyBaseY or math.abs(flyTargetY-flyBaseY)>24 then
            flyBaseY=flyTargetY
        end
    end
    flyBaseY=flyBaseY+(flyTargetY-flyBaseY)*math.min(1,dt*5)
    return flyBaseY
end
local function createFirefly(i)
    local width = Config.FIREFLY_RADIUS * 2
    return {
        x = ((i*0.754877666)%1-0.5)*width,
        z = ((i*0.569840291)%1-0.5)*width,
        height = randf(-0.65,5.4),
        phase = randf(0,6.283),
        rate = randf(0.52,1.14),
        pulse = randf(1.4,2.85),
        radius = randf(1.45,2.35),
        color = i%5==0 and lime or i%3==0 and honey or gold,
        check = 0
    }
end

local function tickFireflies(dt,camPos,camera)
    local center=frameCenter
    if not center then return end
    local cy=flightLevel(center,dt)
    local radius=Config.FIREFLY_RADIUS
    local width=radius*2
    local cx,cz=center.X,center.Z
    local ox,oz=flyAnchor.X-cx,flyAnchor.Z-cz
    local ax,ay,az=cx-camPos.X,cy-camPos.Y,cz-camPos.Z
    local low,high=quality=="Low",quality=="High"
    local sin,cos=math.sin,math.cos
    local maxRange=Config.MAX_RENDER_DISTANCE^2
    for _,f in ipairs(fireflies) do
        local t=elapsed*f.rate+f.phase
        local x=(ox+f.x+1.85*sin(t)+radius)%width-radius
        local z=(oz+f.z+1.65*cos(t*0.78)+radius)%width-radius
        local edge=radius-math.max(math.abs(x),math.abs(z))
        local dx,dz=ax+x,az+z
        if edge>0.08 and (not viewX or dx*viewX+dz*viewZ+ay*viewY > -7*math.abs(viewY)) then
            local y=f.height+0.72*sin(t*1.42)
            local dy=ay+y
            local dist2=dx*dx+dy*dy+dz*dz
            if dist2>0.36 and x*x+z*z<maxRange and inFront(dx,dy,dz) then
                local pos,sc,visible
                if fast then
                    sc,visible=screenXYZ(dx,dy,dz)
                else
                    pos=Vector3.new(cx+x,cy+y,cz+z)
                    sc,visible=WorldToScreen(pos)
                end
                if visible then
                    if elapsed>=f.check or not f.lastSeen or elapsed-f.lastSeen>0.08 then
                        f.blocked=isOccluded(pos or Vector3.new(cx+x,cy+y,cz+z),camera)
                        f.check=elapsed+(low and 0.28 or 0.18)+0.045*f.rate
                    end
                    f.lastSeen=elapsed
                    if not f.blocked then
                        local pulse=0.5+0.5*sin(elapsed*f.pulse+f.phase)
                        local light=(0.44+0.56*pulse*pulse)*math.min(1,edge/3,dist2/4)
                        local r=size*f.radius*math.clamp(24/(math.sqrt(dist2)+6),0.72,1.72)
                        if high and light>0.55 then dot(sc,r*5.2,f.color,light*0.085) end
                        if not low then dot(sc,r*(2.35+0.7*pulse),f.color,light*0.27) end
                        dot(sc,r,f.color,light)
                        if not low and r>1.5 then dot(sc,r*0.53,COL_FIREFLY_CORE,light) end
                    end
                end
            end
        end
    end
end

local field = {}
local fieldRange, fieldMode
local fieldCredits=0
local function distantWeather(camera,cam,dt)
    local limit=Config.MAX_RENDER_DISTANCE
    local center=frameCenter
    local mode=Config.Mode
    local flies=mode=="Fireflies"
    local petals=mode=="Blossoms"
    local rain=not flies and not snowy()
    local start=flies and 18 or petals and 24 or mode=="Drizzle" and 25 or 36
    if not center or limit<start+6 then return end
    if fieldRange~=limit or fieldMode~=mode then
        fieldRange,fieldMode=limit,mode
        field={}
    end
    local high,low=quality=="High",quality=="Low"
    local count=math.floor((high and 92 or low and 32 or 62)*math.min(1.3,density^0.5))
    -- Add a bounded third layer without spreading the inner drops thinner.
    local innerCount=count
    if limit>300 then count=count+math.floor(count*0.65) end
    local rate=high and 4 or low and 2 or 3
    fieldCredits=math.min(rate,fieldCredits+dt*60*rate)
    local budget=math.floor(fieldCredits)
    fieldCredits=fieldCredits-budget
    local middleLimit=math.min(limit,300)
    local mid=math.min(middleLimit,math.max(start*2.2,math.sqrt(start*middleLimit)))
    local range2=limit*limit
    local cx,cz=center.X,center.Z
    local px,py,pz=cam.X,cam.Y,cam.Z
    local falling=mode=="Blizzard" and 24 or Config.SNOW_SPEED
    local speed=rain and (mode=="Drizzle" and 31 or mode=="Thunder" and 85 or 57) or falling
    local height=flies and 0 or petals and 29 or rain and 68 or 52
    local color=flies and gold or petals and blush or rain and COL_RAIN or COL_SNOW_CORE
    local tail=rain and rainDir*(Config.RAIN_LENGTH*size*1.42)
    for i=1,count do
        local f=field[i]
        if not f or f.far~=(i>innerCount) then
            local outer=i%2==0 and middleLimit>mid*1.15
            local span=i>innerCount and limit or (outer and middleLimit or mid)

            local k=i>innerCount and i or math.ceil(i/2)
            local w=span*2
            f={far=i>innerCount,span=span,x=cx+w*((k*0.754877666+(i%2)*0.31)%1-0.5),
               z=cz+w*((k*0.569840291+(i%2)*0.19)%1-0.5),
               phase=(i*0.618034)%1,rate=0.78+0.44*((i*0.35425)%1),
               nextCheck=0, floorAt=0}
            field[i]=f
        end
        local r=f.span
        local x,z=f.x,f.z
        if math.abs(x-cx)>r or math.abs(z-cz)>r then
            x=cx+(x-cx+r)%(2*r)-r
            z=cz+(z-cz+r)%(2*r)-r
            f.x,f.z,f.ground,f.nextCheck,f.floorAt=x,z,nil,0,0
        end
        local dx,dz=x-px,z-pz
        local d2=Config.range2(x,z)
        if d2>start*start and d2<range2 and
           (not viewX or dx*viewX+dz*viewZ+viewY*(center.Y-py)+math.abs(viewY)*(height+20)>-6) then
            if budget>0 and elapsed>=f.floorAt then
                local hit=getGround(x,z,center.Y)
                f.ground=hit and hit.Position.Y or f.ground or center.Y-3
                f.floorAt=elapsed+7+f.phase*4
                budget=budget-1
            end
            if f.ground and (rain or not f.blocked or elapsed>=f.nextCheck) then
                local t=elapsed*f.rate
                local y,fade
                if flies then
                    y=f.ground+2+f.phase*12+1.1*math.sin(t)
                    x=x+2*math.cos(t*0.76)
                    fade=0.55+0.45*math.sin(t*2.1+f.phase*6)^2
                else
                    local phase=f.phase+t*speed/height
                    local cycle=math.floor(phase)
                    local u=phase-cycle
                    if f.cycle~=cycle then
                        f.cycle=cycle
                        f.sx=randf(-1,1)*math.min(r*0.12,15)
                        f.sz=randf(-1,1)*math.min(r*0.12,15)
                        f.nextCheck=0
                    end
                    x,z=x+f.sx,z+f.sz
                    y=f.ground+height*(1-u)
                    fade=math.min(1,u*9,(1-u)*12)
                    if rain and landings and u>0.93 then
                        local impact=Vector3.new(x+0.5*height*rainDir.X,f.ground+0.04,z+0.5*height*rainDir.Z)
                        local p,ok=project(impact)
                        local d=(impact-frameCamera).Magnitude
                        local radius=math.sqrt(Config.range2(impact.X,impact.Z))
                        if ok and radius<limit and not Config.impactBlocked(f,impact,camera) then
                            local age=(u-0.93)/0.07
                            local r=math.max(4.5,(fast and focus or 600)*0.9/math.max(1,d))*math.sqrt(age)
                            local col=COL_SPLASH
                            for k=0,5 do
                                local a=k*math.pi/3
                                local b=(k+1)*math.pi/3
                                stroke(Vector2.new(p.X+math.cos(a)*r,p.Y+math.sin(a)*r*0.28),
                                    Vector2.new(p.X+math.cos(b)*r,p.Y+math.sin(b)*r*0.28),col,1,0.9*(1-age)*math.min(1,(limit-radius)/(limit*0.15)))
                            end
                        end
                    end
                    if rain then
                        x=x+(u-0.5)*height*rainDir.X
                        z=z+(u-0.5)*height*rainDir.Z
                    else
                        x=x+(mode=="Blizzard" and (u-0.5)*26 or 2*math.sin(t+f.phase*6))
                    end
                end
                
                dx,dz=x-px,z-pz
                local dy=y-py
                local dist2=dx*dx+dy*dy+dz*dz
                local radius2=Config.range2(x,z)
                if radius2<range2 and inFront(dx,dy,dz) then
                    local pos,sc,visible
                    if fast then
                        sc,visible=screenXYZ(dx,dy,dz)
                    else
                        pos=Vector3.new(x,y,z)
                        sc,visible=WorldToScreen(pos)
                    end
                    if visible then
                        if rain then
                            pos=pos or Vector3.new(x,y,z)
                            f.blocked=Config.rainBlocked(f,pos,pos+tail,camera)
                        elseif elapsed>=f.nextCheck and budget>0 then
                            f.blocked=isOccluded(pos or Vector3.new(x,y,z),camera)
                            f.nextCheck=elapsed+(flies and 0.52 or 0.37)+0.1*f.phase
                            budget=budget-1
                        end
                        if not f.blocked and (rain or (f.nextCheck>0 and elapsed-f.nextCheck<0.12)) then
                            local dist=math.sqrt(dist2)
                            local radius=math.sqrt(radius2)
                            local edge=r-math.max(math.abs(f.x-cx),math.abs(f.z-cz))
                            local a=fade*math.min(1,edge/(0.09*r),(limit-radius)/(0.12*limit),(radius-start)/7)
                            if a>0.04 then
                                if rain then
                                    local b,ok
                                    if fast then b,ok=screenXYZ(dx+tail.X,dy+tail.Y,dz+tail.Z)
                                    else b,ok=WorldToScreen(pos+tail) end
                                    if ok then
                                        local ux,uy=b.X-sc.X,b.Y-sc.Y
                                        local len=math.sqrt(ux*ux+uy*uy)
                                        local minLen=(mode=="Drizzle" and 3.2 or 6)*size
                                        if len>0.15 and len<minLen then
                                            b=Vector2.new(sc.X+ux*math.min(3,minLen/len),sc.Y+uy*math.min(3,minLen/len))
                                        end
                                        stroke(sc,b,color,1,a*0.9)
                                    end
                                else
                                    local rad=size*math.clamp(1.9-dist*0.0025,1.15,1.75)
                                    if flies and high and a>0.7 then dot(sc,rad*2.8,honey,a*0.2) end
                                    if petals then blossom(sc,rad*2.3,t,a)
                                    else dot(sc,rad,color,a*0.95) end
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
    drops = {}
end

local function clearFlakes()
    s_flakes = {}
end

local function clearFireflies()
    flyAnchor=nil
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
            if drops[i] and drops[i].Line then
                pcall(function() drops[i].Line:Remove() end)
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

local modes = {"Rain","Drizzle","Thunder","Snow","Blizzard","Blossoms","Fireflies"}
local levels = {"Light","Medium","Heavy"}
local qualities = {"Low","Balanced","High"}
local function selectMode(idx,name)
    name = name or modes[idx+1]
    if not name or name==Config.Mode then return end
    Config.Mode = name
    clearDrops()
    clearFireflies()
    clearFlakes()
    activeBolts = {}
    nextBoltTimer = randf(1.2,2.6)
    tune()
end
local function selectDensity(idx,name)
    name = name or levels[idx+1]
    density = name=="Light" and 0.55 or name=="Heavy" and 1.6 or 1
    tune()
end
local function selectQuality(idx,name)
    quality = name or qualities[idx+1]
    tune()
end
local function setSize(v) size = math.clamp(v,65,180)/100 end
local function setDistance(v)
    Config.MAX_RENDER_DISTANCE = math.clamp(v,10,1000)
end
local function setVisibility(v) visibility = math.clamp(v,20,100)/100 end
local function setEnabled(v) Config.Enabled = v end
local function setWind(v) Config.GUST_ENABLED = v end
local function setLandings(v)
    landings = v
    if not v then
        for _,drop in ipairs(drops) do drop.SplashAge = -1 end
        for _,f in ipairs(s_flakes) do if f.Landed then f.LandTimer = 0 end end
    end
end
local function setFlash(v) Config.THUNDER_FLASH_ENABLED = v end

local settingsFile = "WeatherSettings_v1.txt"
local saved = {}
local fields = {}
local saveDelay
local disk = type(readfile)=="function" and type(writefile)=="function"
local function flushSettings()
    if not saveDelay then return end
    saveDelay=nil
    local rows={"WeatherSettings:1"}
    for _,key in ipairs(fields) do
        rows[#rows+1]=key.."="..tostring(saved[key])
    end
    local data=table.concat(rows,"\n").."\n"
    _G.WeatherSettingsV1=data
    if disk then
        local ok,result=pcall(writefile,settingsFile,data)
        if ok and result~=false then
            _G.WeatherSettingsPending=nil
            return
        end
    end
    _G.WeatherSettingsPending=true
end
saveOnCleanup=flushSettings

local function readSettings()
    local data=_G.WeatherSettingsV1
    if disk and not _G.WeatherSettingsPending then
        local ok,text=pcall(readfile,settingsFile)
        if ok and type(text)=="string" then data=text end
    end
    local values={}
    if type(data)=="string" and #data<=4096 and data:match("^WeatherSettings:1[\r\n]") then
        for line in data:gmatch("[^\r\n]+") do
            local key,value=line:match("^([%w_]+)=([%w]+)$")
            if key then values[key]=value end
        end
    end
    return values
end
local loaded=readSettings()
if loaded.weather=="Petals" then loaded.weather="Blossoms" end

local function bind(key,default,apply,options,lo,hi)
    fields[#fields+1]=key
    local function normalize(v)
        if options then
            for i,name in ipairs(options) do
                if v==name or v==i-1 then return name,i-1 end
            end
        elseif lo then
            local n=tonumber(v)
            if n and n>=lo and n<=hi and n==math.floor(n) then return n end
        elseif v==true or v=="true" then return true
        elseif v==false or v=="false" then return false end
    end
    local function update(v,label,initial)
        local value,idx=normalize(v)
        if options and type(label)=="string" then
            local named,index=normalize(label)
            if named then value,idx=named,index end
        end
        if value==nil or value==saved[key] then return end
        saved[key]=value
        if options then apply(idx,value) else apply(value) end
        if not initial then
            saveDelay=0.4
            if not lo then flushSettings() end
        end
    end
    local value=normalize(loaded[key])
    if value==nil then value=default end
    update(value,nil,true)
    return function(v,label) update(v,label,false) end
end
setEnabled=bind("enabled",true,setEnabled)
selectMode=bind("weather","Rain",selectMode,modes)
selectDensity=bind("amount","Medium",selectDensity,levels)
setSize=bind("size",110,setSize,nil,65,180)
setVisibility=bind("visibility",85,setVisibility,nil,20,100)
setDistance=bind("distance",500,setDistance,nil,10,1000)
selectQuality=bind("quality","Balanced",selectQuality,qualities)
setWind=bind("wind",true,setWind)
setLandings=bind("landings",true,setLandings)
setFlash=bind("flash",false,setFlash)
if loaded.lightningFade=="false" then loaded.lightningFadeMs=nil end
Config.setLightningFadeMs=bind("lightningFadeMs",405,function(v) Config.LIGHTNING_FADE_MS=v end,nil,1,2000)
-- Each mode keeps its own color. Original palettes remain available for reset.
local colorModes = {
    Rain={COL_RAIN,COL_SPLASH},
    Drizzle={COL_RAIN,COL_SPLASH},
    Thunder={COL_RAIN,COL_SPLASH},
    Snow={COL_SNOW_CORE,COL_SNOW_ARM,COL_SNOW_LAND},
    Blizzard={COL_SNOW_CORE,COL_SNOW_ARM,COL_SNOW_LAND},
    Blossoms={rose,blush,pollen},
    Fireflies={gold,honey,lime,COL_FIREFLY_CORE}
}
-- The first entry may be white, so choose a useful accent as the reference.
local colorBase = {Rain=COL_RAIN,Drizzle=COL_RAIN,Thunder=COL_RAIN,
    Snow=COL_SNOW_ARM,Blizzard=COL_SNOW_ARM,Blossoms=rose,Fireflies=gold}
local function toHex(c)
    return string.format("%02X%02X%02X",math.floor(c.R*255+0.5),
        math.floor(c.G*255+0.5),math.floor(c.B*255+0.5))
end
local function fromHex(h)
    if type(h)~="string" or not h:match("^%x%x%x%x%x%x$") then return nil end
    return Color3.fromRGB(tonumber(h:sub(1,2),16),tonumber(h:sub(3,4),16),tonumber(h:sub(5,6),16))
end
local function shade(base,original,chosen)
    local d=(original.R+original.G+original.B-base.R-base.G-base.B)/3
    local function channel(v)
        if d>0 then return v+(1-v)*math.min(0.85,d*1.6) end
        return v*(1+math.max(-0.8,d*1.6))
    end
    return Color3.new(channel(chosen.R),channel(chosen.G),channel(chosen.B))
end
-- Preserve colors saved by the older preset menu.
local legacyBolt={Ice="64C8FF",Violet="B473FF",Gold="FFC355"}
fields[#fields+1]="lightningHex"
saved.lightningHex=legacyBolt[loaded.lightning] or
    (loaded.lightning~="Original" and fromHex(loaded.lightningHex) and loaded.lightningHex) or toHex(corona)
local rebuildMenu=false
local function refreshPalette()
    paletteMap={}
    local mode=Config.Mode
    local key="color"..mode
    local chosen=fromHex(saved[key] or "")
    if saved["custom"..mode] and chosen then
        local base=colorBase[mode]
        for _,original in ipairs(colorModes[mode]) do
            paletteMap[original]=shade(base,original,chosen)
        end
    end
    if mode=="Thunder" and saved.lightningHex~=toHex(corona) then
        local light=fromHex(saved.lightningHex)
        if light then
            for _,original in ipairs({corona,filament,COL_BOLT_CORE}) do
                paletteMap[original]=shade(corona,original,light)
            end
        end
    end
    for _,drop in ipairs(drops) do
        drop.Line.Color=paletteMap[COL_RAIN] or COL_RAIN
    end
end
local function saveColorSetting(key,value)
    if saved[key]==value then return end
    saved[key]=value
    saveDelay=0.4
    refreshPalette()
end
local colorCallbacks={}
local colorVersions={}
local colorWidgets={}
local resettingColor={}
for _,mode in ipairs(modes) do
    local customKey,colorKey="custom"..mode,"color"..mode
    fields[#fields+1]=customKey
    fields[#fields+1]=colorKey
    saved[customKey]=loaded[customKey]=="true"
    local defaultHex=toHex(colorBase[mode])
    saved[colorKey]=saved[customKey] and fromHex(loaded[colorKey]) and loaded[colorKey] or defaultHex
    colorCallbacks[mode]={
        toggle=function(v) saveColorSetting(customKey,v==true) end,
        pick=function(c)
            if resettingColor[mode] then return end
            if c and c.R and c.G and c.B then
                local hex=toHex(c)
                saveColorSetting(colorKey,hex)
                saveColorSetting(customKey,hex~=defaultHex)
            end
        end,
        reset=function()
            saveColorSetting(customKey,false)
            saveColorSetting(colorKey,defaultHex)
            resettingColor[mode]=true
            local widget=colorWidgets[mode]
            local id=(mode=="Thunder" and "wt_storm_rain_v2_" or "wt_type_color_"..mode.."_")..(colorVersions[mode] or 0)
            if widget then pcall(function() widget:SetValue(colorBase[mode]) end) end
            pcall(function() UI.SetValue(id,colorBase[mode]) end)
            resettingColor[mode]=nil
            colorVersions[mode]=(colorVersions[mode] or 0)+1
            rebuildMenu=true
        end
    }
end
refreshPalette()
local function comboIndex(list,name)
    for i,v in ipairs(list) do if v==name then return i-1 end end
    return 0
end

local syncingTypes=false
local function chooseWeather(index,mode,value)
    if syncingTypes then return end
    if value and Config.Mode~=mode then
        selectMode(index-1,mode)
        refreshPalette()
        rebuildMenu=true
    end
    syncingTypes=true
    for _,name in ipairs(modes) do
        pcall(function() UI.SetValue("wt_type_"..name,name==Config.Mode) end)
    end
    syncingTypes=false
end
pcall(function() UI.RemoveTab("Weather") end)
local function drawMenu(tab)
    local scene = tab:Section("Weather","Left")
    scene:Toggle("wt_en","Enabled",saved.enabled,setEnabled)
    scene:Combo("wt_density","Amount",levels,comboIndex(levels,saved.amount),selectDensity)
    scene:SliderInt("wt_size_pct","Particle size (%)",65,180,saved.size,setSize)
    scene:SliderInt("wt_visibility_pct","Visibility (%)",20,100,saved.visibility,setVisibility)
    scene:SliderInt("wt_distance","Render distance (studs)",10,1000,saved.distance,setDistance)
    scene:Combo("wt_quality","Quality",qualities,comboIndex(qualities,saved.quality),selectQuality)
    local types=tab:Section("Weather types  v2","Left")
    for index,mode in ipairs(modes) do
        local cb=colorCallbacks[mode]
        local c=fromHex(saved["color"..mode]) or colorBase[mode]
        local version=colorVersions[mode] or 0
        local thunder=mode=="Thunder" and Config.Mode=="Thunder"
        types:Toggle("wt_type_"..mode,thunder and "Thunder  -  Rain / Lightning" or mode,Config.Mode==mode,function(v)
            chooseWeather(index,mode,v)
        end)
        local pickerId=(thunder and "wt_storm_rain_v2_" or "wt_type_color_"..mode.."_")..version
        if thunder then
            local bolt=fromHex(saved.lightningHex) or corona
            colorWidgets[mode]=nil
            types:ColorPicker2(pickerId,{c.R,c.G,c.B,1},"wt_storm_bolt_v2",{bolt.R,bolt.G,bolt.B,1},
                function(rainColor,_,boltColor)
                    if resettingColor[mode] then return end
                    if rainColor then cb.pick(rainColor) end
                    if boltColor then saveColorSetting("lightningHex",toHex(boltColor)) end
                end)
            types:SliderInt("wt_storm_duration_v2","Lightning fade time (Default is 405 ms)",1,2000,
                saved.lightningFadeMs,Config.setLightningFadeMs)
        else
            colorWidgets[mode]=types:ColorPicker(pickerId,c.R,c.G,c.B,1,cb.pick)
        end
    end
    local effects = tab:Section("Effects","Right")
    effects:Toggle("wt_wind","Wind gusts",saved.wind,setWind)
    effects:Toggle("wt_land","Landing effects",saved.landings,setLandings)
    effects:Toggle("wt_tfe","Thunder screen flash",saved.flash,setFlash)
    local reset=tab:Section("Colors","Right")
    reset:Button("Reset selected weather color",function() colorCallbacks[Config.Mode].reset() end)
end
pcall(function() UI.AddTab("Weather",drawMenu) end)

nextBoltTimer = randf(Config.THUNDER_BOLT_MIN_INTERVAL, Config.THUNDER_BOLT_MAX_INTERVAL)
gustNextTimer = randf(Config.GUST_MIN_INTERVAL, Config.GUST_MAX_INTERVAL)

cleanupConnection = RunService.RenderStepped:Connect(function(dt)
    if rebuildMenu then
        rebuildMenu=false
        pcall(function()
            UI.RemoveTab("Weather")
            UI.AddTab("Weather",drawMenu)
        end)
    end
    if saveDelay then
        saveDelay=saveDelay-(dt or 0.016)
        if saveDelay<=0 then flushSettings() end
    end
    local camera = Workspace.CurrentCamera
    if not Config.Enabled or not camera then
        if hidden then return end
        hidden = true
    else
        hidden = false
        if dt and dt<=0 then return end
    end

    local prevLines   = activeLines
    local prevCircles = activeCircles
    local prevTris    = activeTris
    activeLines   = 0
    activeCircles = 0
    activeTris    = 0

    if hidden then
        for _, d in ipairs(drops) do
            if d.Showing then d.Line.Visible = false end
            d.Showing = false
        end
        if flashSquare then flashSquare.Visible = false end
        flashAge = -1
        hideUnused(prevLines, prevCircles, prevTris)
        return
    end

    local cf=camera.CFrame
    local camPos=cf.Position
    local clampedDt = math.min(dt or 0.016, 0.1)
    elapsed = elapsed + clampedDt
    frameCamera = camPos
    local look=cf.LookVector
    forwardX, forwardZ = nil,nil
    updateBounds(camera)
    viewX=nil
    if look then
        viewX,viewY,viewZ=look.X,look.Y,look.Z
        local len = math.sqrt(look.X^2+look.Z^2)
        if len>0.2 then forwardX,forwardZ = look.X/len,look.Z/len end
    end

    prepareProjection(camera)
    local character = player.Character
    if character ~= lastCharacter then
        lastCharacter = character
        if character then
            occlusionParams.FilterDescendantsInstances = {character}
            groundParams.FilterDescendantsInstances    = {character}
        else
            occlusionParams.FilterDescendantsInstances = {}
            groundParams.FilterDescendantsInstances    = {}
        end
    end
    recycleBudget=math.max(2,math.ceil((quality=='Low' and 10 or 18)*math.min(1,clampedDt*60)))
    frameCenter = getPlayerPos(character) or camPos


    if Config.Mode~="Fireflies" then updateGust(clampedDt) end

    if Config.Mode ~= "Thunder" and (#activeBolts>0 or flashAge>=0) then
        if #activeBolts > 0 then activeBolts = {} end
        if flashSquare then flashSquare.Visible = false end
        flashAge = -1
    end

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
        if Config.underCover() then
            for _,drop in ipairs(drops) do
                if drop.Showing then drop.Line.Visible=false end
                drop.Showing,drop.SplashAge,drop.sightUntil=false,-1,nil
            end
            if flashSquare then flashSquare.Visible=false end
            flashAge=-1
            if #activeBolts>0 then activeBolts={} end
            hideUnused(prevLines,prevCircles,prevTris)
            return
        end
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

    distantWeather(camera,camPos,clampedDt)
    hideUnused(prevLines, prevCircles, prevTris)
end)
