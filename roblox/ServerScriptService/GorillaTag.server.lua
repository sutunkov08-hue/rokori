local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PhysicsService = game:GetService("PhysicsService")

local REMOTE_NAME = "GorillaTagHandTargets"
local HAND_GROUP = "GorillaTagHand"
local CHARACTER_GROUP = "GorillaTagCharacter"
local HAND_RADIUS = 0.17
local MAX_REACH = 2.35
local STROKE_MIN_SPEED = 3.2
local STROKE_COOLDOWN = 0.09
local STROKE_RESPONSE = 0.46
local MAX_STROKE_DELTA_V = 7.5
local REACH_RESPONSE = 14
local MAX_REACH_DELTA_V = 4
local GRIP_RELEASE_HEIGHT = 0.34
local GRIP_RELEASE_SIDE = 0.58
local GRIP_COOLDOWN = 0.18

local contexts = {}
local loadingCharacters = {}

local function finiteNumber(value)
    return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function finiteVector(value)
    return typeof(value) == "Vector3"
        and finiteNumber(value.X)
        and finiteNumber(value.Y)
        and finiteNumber(value.Z)
end

local function registerCollisionGroup(name)
    pcall(function()
        PhysicsService:RegisterCollisionGroup(name)
    end)
end

local function setCollision(groupA, groupB, collidable)
    pcall(function()
        PhysicsService:CollisionGroupSetCollidable(groupA, groupB, collidable)
    end)
end

registerCollisionGroup(HAND_GROUP)
registerCollisionGroup(CHARACTER_GROUP)
setCollision(HAND_GROUP, CHARACTER_GROUP, false)
setCollision(HAND_GROUP, HAND_GROUP, false)
setCollision(HAND_GROUP, Enum.CollisionGroup.Default, true)
setCollision(CHARACTER_GROUP, CHARACTER_GROUP, true)
setCollision(CHARACTER_GROUP, Enum.CollisionGroup.Default, true)

local function appearanceLoaded(character)
    return character:FindFirstChild("HumanoidRootPart") ~= nil
        and character:FindFirstChild("Humanoid") ~= nil
        and character:FindFirstChild("Head") ~= nil
        and (character:FindFirstChild("Torso") ~= nil or character:FindFirstChild("UpperTorso") ~= nil)
end

local function waitForAppearance(character)
    if not appearanceLoaded(character) then
        character.CharacterAppearanceLoaded:Wait()
    end
end

local function isFromCharacter(instance, character)
    return instance == character or character:IsAncestorOf(instance)
end

local function isSurface(instance)
    if instance == workspace.Terrain then
        return true
    end
    return instance:IsA("BasePart") and instance.CanCollide
end

local function attachment(parent, name)
    local result = Instance.new("Attachment")
    result.Name = name
    result.Parent = parent
    return result
end

local function quaternionRotation(w, x, y, z)
    local xx = x * x
    local yy = y * y
    local zz = z * z
    local xy = x * y
    local xz = x * z
    local yz = y * z
    local wx = w * x
    local wy = w * y
    local wz = w * z

    local r00 = 1 - 2 * (yy + zz)
    local r01 = 2 * (xy - wz)
    local r02 = 2 * (xz + wy)
    local r10 = 2 * (xy + wz)
    local r11 = 1 - 2 * (xx + zz)
    local r12 = 2 * (yz - wx)
    local r20 = 2 * (xz - wy)
    local r21 = 2 * (yz + wx)
    local r22 = 1 - 2 * (xx + yy)

    return CFrame.fromMatrix(
        Vector3.new(0, 0, 0),
        Vector3.new(r00, r10, r20),
        Vector3.new(r01, r11, r21),
        Vector3.new(r02, r12, r22)
    )
end

local function rotationBetween(from, to)
    local axis = from:Cross(to)
    local dot = math.clamp(from:Dot(to), -1, 1)

    if axis.Magnitude < 0.00001 then
        if dot > 0 then
            return CFrame.new()
        end
        axis = from:Cross(Vector3.new(0, 1, 0))
        if axis.Magnitude < 0.00001 then
            axis = from:Cross(Vector3.new(1, 0, 0))
        end
        axis = axis.Unit
        return quaternionRotation(0, axis.X, axis.Y, axis.Z)
    end

    axis = axis.Unit
    local angle = math.acos(dot)
    local half = angle * 0.5
    local sine = math.sin(half)
    return quaternionRotation(math.cos(half), axis.X * sine, axis.Y * sine, axis.Z * sine)
end

local function aimMotorAt(motor, targetPosition)
    if not motor.Part0 or not motor.Part1 then
        return
    end

    local jointCFrame = motor.Part0.CFrame * motor.C0
    local partCFrame = motor.Part1.CFrame
    local offset = partCFrame.Position - jointCFrame.Position
    local length = offset.Magnitude
    local toTarget = targetPosition - jointCFrame.Position

    if length < 0.001 or toTarget.Magnitude < 0.001 then
        return
    end

    local currentDirection = offset.Unit
    local desiredDirection = toTarget.Unit
    local desiredRotation = rotationBetween(currentDirection, desiredDirection) * partCFrame.Rotation
    local desiredPartCFrame = CFrame.new(jointCFrame.Position + desiredDirection * length) * desiredRotation
    motor.C1 = desiredPartCFrame:Inverse() * jointCFrame
end

local function armMotors(character, side)
    local names = if side == "Left"
        then { "LeftUpperArm", "LeftLowerArm", "LeftHand", "Left Arm", "Left Hand" }
        else { "RightUpperArm", "RightLowerArm", "RightHand", "Right Arm", "Right Hand" }
    local result = {}

    for _, name in ipairs(names) do
        local part = character:FindFirstChild(name)
        if part then
            local motor = part:FindFirstChildOfClass("Motor6D")
            if motor and motor.Part1 == part then
                table.insert(result, motor)
            end
        end
    end

    return result
end

local function initialHandPosition(context, side)
    local root = context.root
    local shoulder = side == "Left" and context.leftShoulder or context.rightShoulder
    local forward = root.CFrame.LookVector
    forward = Vector3.new(forward.X, 0, forward.Z)
    if forward.Magnitude < 0.001 then
        forward = context.lastForward or Vector3.new(0, 0, -1)
    else
        forward = forward.Unit
        context.lastForward = forward
    end

    local sideSign = side == "Left" and -1 or 1
    local right = root.CFrame.RightVector
    right = Vector3.new(right.X, 0, right.Z)
    if right.Magnitude > 0.001 then
        right = right.Unit
    else
        right = Vector3.new(1, 0, 0)
    end

    return shoulder.Position + forward * 0.35 - Vector3.new(0, 0.2, 0) + right * (sideSign * 0.08)
end

local function findContactNormal(hand, character)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { character, hand.physical, hand.target }

    local directions = {}
    if hand.physical.Velocity.Magnitude > 0.5 then
        table.insert(directions, hand.physical.Velocity.Unit)
    end
    table.insert(directions, Vector3.new(0, -1, 0))

    local toTarget = hand.target.Position - hand.physical.Position
    if toTarget.Magnitude > 0.1 then
        table.insert(directions, toTarget.Unit)
    end

    for _, direction in ipairs(directions) do
        local result = workspace:Raycast(hand.physical.Position, direction * (HAND_RADIUS * 3), params)
        if result then
            return result.Normal
        end
    end

    return Vector3.new(0, 1, 0)
end

local function gripHand(context, hand, surface)
    if context.currentTime < hand.gripEnabledAt then
        return
    end

    hand.gripped = true
    hand.gripPart = surface
    hand.gripPoint = hand.physical.Position
    hand.gripCFrame = hand.physical.CFrame
    hand.contactNormal = findContactNormal(hand, context.character)
    hand.seek.Enabled = false
    hand.physical.Anchored = true
end

local function releaseHand(context, hand)
    hand.gripped = false
    hand.gripPart = nil
    hand.gripEnabledAt = context.currentTime + GRIP_COOLDOWN
    hand.physical.Anchored = false
    hand.seek.Position = hand.target.Position
    hand.seek.Enabled = true
end

local function shouldRelease(hand)
    local offset = hand.target.Position - hand.gripPoint
    local horizontal = Vector3.new(offset.X, 0, offset.Z).Magnitude
    local awayFromSurface = offset:Dot(hand.contactNormal)

    return offset.Y > GRIP_RELEASE_HEIGHT
        or horizontal > GRIP_RELEASE_SIDE
        or awayFromSurface > GRIP_RELEASE_HEIGHT
        or offset.Magnitude > MAX_REACH * 0.95
end

local function validTouch(context, hand, other)
    return not hand.gripped
        and context.currentTime >= hand.gripEnabledAt
        and other ~= hand.physical
        and other ~= hand.target
        and not isFromCharacter(other, context.character)
        and isSurface(other)
end

local function createHand(context, side)
    local target = Instance.new("Part")
    target.Name = side .. "TargetHand"
    target.Size = Vector3.new(0.08, 0.08, 0.08)
    target.Transparency = 1
    target.Anchored = true
    target.CanCollide = false
    target.CanTouch = false
    target.CanQuery = false

    local physical = Instance.new("Part")
    physical.Name = side .. "PhysicalHand"
    physical.Shape = Enum.PartType.Ball
    physical.Size = Vector3.new(HAND_RADIUS * 2, HAND_RADIUS * 2, HAND_RADIUS * 2)
    physical.Transparency = 1
    physical.CanCollide = true
    physical.CanTouch = true
    physical.CanQuery = false
    physical.CustomPhysicalProperties = PhysicalProperties.new(1, 0.95, 0.05)
    physical.CollisionGroup = HAND_GROUP

    local initialPosition = initialHandPosition(context, side)
    target.Position = initialPosition
    physical.Position = initialPosition
    target.Parent = context.folder
    physical.Parent = context.folder
    pcall(function()
        physical:SetNetworkOwner(nil)
    end)

    local seek = Instance.new("BodyPosition")
    seek.Name = "HandSeek"
    seek.MaxForce = 100000
    seek.P = 6000
    seek.D = 1200
    seek.Position = initialPosition
    seek.Parent = physical

    local hand = {
        side = side,
        physical = physical,
        target = target,
        seek = seek,
        motors = armMotors(context.character, side),
        gripped = false,
        gripEnabledAt = 0,
        gripPoint = initialPosition,
        gripCFrame = CFrame.new(initialPosition),
        contactNormal = Vector3.new(0, 1, 0),
        previousTargetPosition = initialPosition,
        targetVelocity = Vector3.new(0, 0, 0),
        lastStrokeAt = -1,
    }

    physical.Touched:Connect(function(other)
        if validTouch(context, hand, other) then
            gripHand(context, hand, other)
        end
    end)

    return hand
end

local function createUprightReference(folder, root)
    local reference = Instance.new("Part")
    reference.Name = "GorillaTagUprightReference"
    reference.Size = Vector3.new(0.1, 0.1, 0.1)
    reference.Transparency = 1
    reference.Anchored = true
    reference.CanCollide = false
    reference.CanTouch = false
    reference.CanQuery = false
    reference.Parent = folder

    local rootAttachment = attachment(root, "GorillaTagUpright")
    local referenceAttachment = attachment(reference, "GorillaTagUpright")
    local align = Instance.new("AlignOrientation")
    align.Name = "GorillaTagUprightAlign"
    align.Mode = Enum.AlignmentMode.TwoAttachment
    align.Attachment0 = rootAttachment
    align.Attachment1 = referenceAttachment
    align.Enabled = true
    align.Parent = root

    return reference
end

local function clampTarget(position, shoulder, root)
    local origin = shoulder and shoulder.Parent and shoulder.Position or root.Position
    local offset = position - origin
    if offset.Magnitude > MAX_REACH then
        return origin + offset.Unit * MAX_REACH
    end
    return position
end

local function updateUpright(context)
    local root = context.root
    local look = root.CFrame.LookVector
    look = Vector3.new(look.X, 0, look.Z)

    if look.Magnitude > 0.001 then
        look = look.Unit
        context.lastForward = look
    else
        look = context.lastForward or Vector3.new(0, 0, -1)
    end

    context.uprightReference.CFrame = CFrame.lookAt(root.Position, root.Position + look)
end

local function constrainReach(context, hand)
    local root = context.root
    local toHand = hand.physical.Position - root.Position
    local distance = toHand.Magnitude

    if distance <= MAX_REACH or distance < 0.001 then
        return
    end

    local direction = toHand.Unit
    local radialVelocity = root.Velocity:Dot(direction)
    if radialVelocity < 0 then
        root.Velocity = root.Velocity - direction * radialVelocity
    end

    local stretch = distance - MAX_REACH
    local deltaV = math.min(stretch * REACH_RESPONSE * context.deltaTime, MAX_REACH_DELTA_V)
    root:ApplyImpulse(direction * (root:GetMass() * deltaV))
end

local function applyStroke(context, hand)
    local root = context.root
    local targetVelocity = hand.targetVelocity
    local horizontalSpeed = Vector3.new(targetVelocity.X, 0, targetVelocity.Z).Magnitude
    local pushingIntoSurface = targetVelocity:Dot(hand.contactNormal) < -STROKE_MIN_SPEED * 0.5
    local paddlingOnFloor = hand.contactNormal.Y > 0.55 and horizontalSpeed > STROKE_MIN_SPEED

    if not (pushingIntoSurface or paddlingOnFloor) then
        return
    end
    if targetVelocity.Magnitude < STROKE_MIN_SPEED then
        return
    end
    if context.currentTime - hand.lastStrokeAt < STROKE_COOLDOWN then
        return
    end

    local relativeVelocity = targetVelocity - root.Velocity
    if relativeVelocity.Magnitude < 0.1 then
        return
    end

    local deltaV = relativeVelocity * -STROKE_RESPONSE
    if deltaV.Magnitude > MAX_STROKE_DELTA_V then
        deltaV = deltaV.Unit * MAX_STROKE_DELTA_V
    end

    root:ApplyImpulse(root:GetMass() * deltaV)
    hand.lastStrokeAt = context.currentTime
end

local function tryTouchingSurfaces(context, hand)
    if hand.gripped or context.currentTime < hand.gripEnabledAt then
        return
    end

    for _, other in ipairs(hand.physical:GetTouchingParts()) do
        if validTouch(context, hand, other) then
            gripHand(context, hand, other)
            return
        end
    end
end

local function updateHand(context, hand, deltaTime)
    local safeDelta = math.max(deltaTime, 1 / 240)
    hand.targetVelocity = (hand.target.Position - hand.previousTargetPosition) / safeDelta
    hand.previousTargetPosition = hand.target.Position

    tryTouchingSurfaces(context, hand)

    if hand.gripped then
        if not hand.gripPart or not hand.gripPart.Parent or shouldRelease(hand) then
            releaseHand(context, hand)
        else
            constrainReach(context, hand)
            applyStroke(context, hand)
        end
    else
        hand.seek.Position = hand.target.Position
        hand.seek.Enabled = true
    end

    for _, motor in ipairs(hand.motors) do
        aimMotorAt(motor, hand.physical.Position)
    end
end

local function cleanupCharacter(character)
    local context = contexts[character]
    if not context then
        return
    end

    contexts[character] = nil
    if context.folder and context.folder.Parent then
        context.folder:Destroy()
    end
end

local function setupCharacter(player, character)
    if loadingCharacters[character] or contexts[character] then
        return
    end

    loadingCharacters[character] = true
    local humanoid = character:WaitForChild("Humanoid")
    local root = character:WaitForChild("HumanoidRootPart")
    waitForAppearance(character)

    if not character.Parent or contexts[character] then
        loadingCharacters[character] = nil
        return
    end

    humanoid = character:FindFirstChildOfClass("Humanoid") or humanoid
    root = character:FindFirstChild("HumanoidRootPart") or root
    humanoid.WalkSpeed = 0
    humanoid.JumpPower = 0
    humanoid.JumpHeight = 0
    humanoid.AutoRotate = false
    humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
    pcall(function()
        root:SetNetworkOwner(nil)
    end)

    local legNames = {
        "Left Leg",
        "Right Leg",
        "LeftUpperLeg",
        "LeftLowerLeg",
        "LeftFoot",
        "RightUpperLeg",
        "RightLowerLeg",
        "RightFoot",
    }

    for _, name in ipairs(legNames) do
        local leg = character:FindFirstChild(name)
        if leg then
            leg.Transparency = 1
            leg.CanCollide = false
            leg.CanTouch = false
            leg.CanQuery = false
            leg.Massless = true
        end
    end

    for _, descendant in ipairs(character:GetDescendants()) do
        if descendant:IsA("BasePart") then
            descendant.CollisionGroup = CHARACTER_GROUP
        end
    end

    local folder = Instance.new("Folder")
    folder.Name = "GorillaTag" .. player.UserId
    folder.Parent = workspace

    local context = {
        player = player,
        character = character,
        humanoid = humanoid,
        root = root,
        folder = folder,
        leftShoulder = character:FindFirstChild("LeftUpperArm") or character:FindFirstChild("Left Arm") or root,
        rightShoulder = character:FindFirstChild("RightUpperArm") or character:FindFirstChild("Right Arm") or root,
        currentTime = 0,
        deltaTime = 1 / 60,
        lastForward = Vector3.new(0, 0, -1),
    }

    contexts[character] = context
    context.uprightReference = createUprightReference(folder, root)
    context.leftHand = createHand(context, "Left")
    context.rightHand = createHand(context, "Right")

    humanoid.Died:Connect(function()
        cleanupCharacter(character)
    end)
    player.CharacterRemoving:Connect(function(removed)
        if removed == character then
            cleanupCharacter(character)
        end
    end)

    loadingCharacters[character] = nil
end

local function connectPlayer(player)
    player.CharacterAdded:Connect(function(character)
        setupCharacter(player, character)
    end)

    if player.Character then
        setupCharacter(player, player.Character)
    end
end

local remote = ReplicatedStorage:FindFirstChild(REMOTE_NAME)
if not remote then
    remote = Instance.new("RemoteEvent")
    remote.Name = REMOTE_NAME
    remote.Parent = ReplicatedStorage
end

remote.OnServerEvent:Connect(function(player, leftPosition, rightPosition)
    local character = player.Character
    local context = character and contexts[character]
    if not context or not context.leftHand or not context.rightHand then
        return
    end
    if not finiteVector(leftPosition) or not finiteVector(rightPosition) then
        return
    end
    if context.humanoid.Health <= 0 then
        return
    end

    local root = context.root
    if (leftPosition - root.Position).Magnitude > MAX_REACH * 3 then
        return
    end
    if (rightPosition - root.Position).Magnitude > MAX_REACH * 3 then
        return
    end

    context.leftHand.target.Position = clampTarget(leftPosition, context.leftShoulder, root)
    context.rightHand.target.Position = clampTarget(rightPosition, context.rightShoulder, root)
end)

for _, player in ipairs(Players:GetPlayers()) do
    connectPlayer(player)
end
Players.PlayerAdded:Connect(connectPlayer)

RunService.Heartbeat:Connect(function(deltaTime)
    for _, context in pairs(contexts) do
        context.currentTime = context.currentTime + deltaTime
        context.deltaTime = deltaTime
    end

    for character, context in pairs(contexts) do
        if not character.Parent then
            cleanupCharacter(character)
        else
            updateUpright(context)
            updateHand(context, context.leftHand, deltaTime)
            updateHand(context, context.rightHand, deltaTime)
        end
    end
end)
