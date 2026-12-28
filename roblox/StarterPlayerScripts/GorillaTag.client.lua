local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local Player = Players.LocalPlayer
local REMOTE_NAME = "GorillaTagHandTargets"
local MAX_REACH = 2.35
local MOUSE_SENSITIVITY = 0.0025
local HAND_SENSITIVITY = 0.006
local RETURN_SPEED = 11
local THIRD_PERSON_DISTANCE = 5
local MIN_PITCH = -1.45
local MAX_PITCH = 1.45

local remote = ReplicatedStorage:WaitForChild(REMOTE_NAME, 30)
if not remote then
    return
end

local camera = workspace.CurrentCamera
local currentCharacter = nil
local currentHumanoid = nil
local currentRoot = nil
local leftShoulder = nil
local rightShoulder = nil
local leftTarget = nil
local rightTarget = nil
local loadingCharacter = nil
local cameraYaw = 0
local cameraPitch = 0
local firstPerson = false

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

local function clampToReach(target, shoulder)
    if not target or not shoulder then
        return target
    end

    local offset = target - shoulder.Position
    if offset.Magnitude > MAX_REACH then
        return shoulder.Position + offset.Unit * MAX_REACH
    end
    return target
end

local function restTarget(side)
    if not currentRoot then
        return nil
    end

    local shoulder = side == "Left" and leftShoulder or rightShoulder
    if not shoulder then
        shoulder = currentRoot
    end

    local forward = currentRoot.CFrame.LookVector
    forward = Vector3.new(forward.X, 0, forward.Z)
    if forward.Magnitude < 0.001 then
        forward = Vector3.new(0, 0, -1)
    else
        forward = forward.Unit
    end

    local right = currentRoot.CFrame.RightVector
    right = Vector3.new(right.X, 0, right.Z)
    if right.Magnitude < 0.001 then
        right = Vector3.new(1, 0, 0)
    else
        right = right.Unit
    end

    local sideSign = side == "Left" and -1 or 1
    return shoulder.Position + forward * 0.35 - Vector3.new(0, 0.2, 0) + right * (sideSign * 0.08)
end

local function setupCharacter(character)
    if loadingCharacter == character or character ~= Player.Character then
        return
    end

    loadingCharacter = character
    local humanoid = character:WaitForChild("Humanoid")
    local root = character:WaitForChild("HumanoidRootPart")
    waitForAppearance(character)

    if character ~= Player.Character then
        loadingCharacter = nil
        return
    end

    currentCharacter = character
    currentHumanoid = character:FindFirstChildOfClass("Humanoid") or humanoid
    currentRoot = character:FindFirstChild("HumanoidRootPart") or root
    leftShoulder = character:FindFirstChild("LeftUpperArm") or character:FindFirstChild("Left Arm") or currentRoot
    rightShoulder = character:FindFirstChild("RightUpperArm") or character:FindFirstChild("Right Arm") or currentRoot
    leftTarget = restTarget("Left")
    rightTarget = restTarget("Right")

    local yaw, pitch = camera.CFrame:ToEulerAnglesYXZ()
    cameraYaw = yaw
    cameraPitch = math.clamp(pitch, MIN_PITCH, MAX_PITCH)
    camera.CameraType = Enum.CameraType.Scriptable
    camera.CameraSubject = currentHumanoid
    loadingCharacter = nil
end

Player.CharacterAdded:Connect(setupCharacter)
if Player.Character then
    setupCharacter(Player.Character)
end

UserInputService.InputChanged:Connect(function(input)
    if input.UserInputType ~= Enum.UserInputType.MouseMovement then
        return
    end
    if UserInputService:GetFocusedTextBox() then
        return
    end

    local delta = UserInputService:GetMouseDelta()
    local qDown = UserInputService:IsKeyDown(Enum.KeyCode.Q)
    local eDown = UserInputService:IsKeyDown(Enum.KeyCode.E)

    if qDown or eDown then
        if not currentRoot or not currentHumanoid or currentHumanoid.Health <= 0 then
            return
        end

        local rotation = camera.CFrame.Rotation
        local movement = rotation.RightVector * (delta.X * HAND_SENSITIVITY)
            + rotation.UpVector * (-delta.Y * HAND_SENSITIVITY)

        if qDown then
            leftTarget = clampToReach(leftTarget + movement, leftShoulder)
        end
        if eDown then
            rightTarget = clampToReach(rightTarget + movement, rightShoulder)
        end
    else
        cameraYaw = cameraYaw - delta.X * MOUSE_SENSITIVITY
        cameraPitch = math.clamp(cameraPitch - delta.Y * MOUSE_SENSITIVITY, MIN_PITCH, MAX_PITCH)
    end
end)

UserInputService.InputBegan:Connect(function(input, processed)
    if processed then
        return
    end
    if input.KeyCode == Enum.KeyCode.V then
        firstPerson = not firstPerson
    end
end)

RunService.Heartbeat:Connect(function(deltaTime)
    if not currentRoot or not currentHumanoid or currentHumanoid.Health <= 0 then
        return
    end

    local qDown = UserInputService:IsKeyDown(Enum.KeyCode.Q)
    local eDown = UserInputService:IsKeyDown(Enum.KeyCode.E)
    local desiredBehavior = if qDown or eDown
        then Enum.MouseBehavior.LockCurrentPosition
        else Enum.MouseBehavior.Default

    if UserInputService.MouseBehavior ~= desiredBehavior then
        UserInputService.MouseBehavior = desiredBehavior
    end

    local returnAlpha = 1 - math.exp(-RETURN_SPEED * math.max(deltaTime, 0))
    if not qDown then
        leftTarget = leftTarget:Lerp(restTarget("Left"), returnAlpha)
    end
    if not eDown then
        rightTarget = rightTarget:Lerp(restTarget("Right"), returnAlpha)
    end

    leftTarget = clampToReach(leftTarget, leftShoulder)
    rightTarget = clampToReach(rightTarget, rightShoulder)
    remote:FireServer(leftTarget, rightTarget)
end)

RunService.RenderStepped:Connect(function()
    if not currentCharacter or not currentRoot or not currentHumanoid then
        return
    end

    local head = currentCharacter:FindFirstChild("Head")
    local eyePosition = if head
        then head.Position + Vector3.new(0, head.Size.Y * 0.2, 0)
        else currentRoot.Position + Vector3.new(0, 2, 0)
    local rotation = CFrame.fromEulerAnglesYXZ(cameraYaw, cameraPitch, 0)

    if firstPerson then
        eyePosition = eyePosition + rotation.LookVector * 0.35
        camera.CFrame = CFrame.new(eyePosition) * rotation
        return
    end

    local desiredPosition = eyePosition - rotation.LookVector * THIRD_PERSON_DISTANCE
    local direction = desiredPosition - eyePosition
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { currentCharacter }
    local result = workspace:Raycast(eyePosition, direction, params)
    local cameraPosition = desiredPosition

    if result then
        local distance = math.max((result.Position - eyePosition).Magnitude - 0.25, 0.35)
        cameraPosition = eyePosition + direction.Unit * distance
    end

    camera.CFrame = CFrame.new(cameraPosition) * rotation
end)
