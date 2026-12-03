--[[
	DynamicMovementClient
	다이나믹 무브먼트 컨트롤러 실행. (설정: ReplicatedStorage.DynamicMovement.Config)

	다른 LocalScript(무기 시스템 등)에서 접근:
		local Movement = require(game.ReplicatedStorage.DynamicMovement.MovementController).Get()
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Root = ReplicatedStorage:WaitForChild("DynamicMovement")
local MovementController = require(Root:WaitForChild("MovementController"))

local controller = MovementController.new()
controller:Start()
