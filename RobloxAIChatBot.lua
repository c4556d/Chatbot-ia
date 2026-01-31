-- ============================
-- ROBLOX AI CHATBOT SCRIPT
-- Ubicación: StarterPlayer > StarterPlayerScripts
-- ============================

repeat task.wait() until game:IsLoaded()

-- Servicios
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local TextChatService = game:GetService("TextChatService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- Solicitud HTTP (compatibilidad con diferentes executors)
local HttpRequest = (syn and syn.request) or (http and http.request) or http_request or (fluxus and fluxus.request) or request

-- Variables globales
local LP = Players.LocalPlayer
local playerGui = LP:WaitForChild("PlayerGui")

-- Configuración persistente
local CONFIG = {
	API_KEY_FILE = "AIBot_API_Key.txt",
	CHAT_LOG_FILE = "AIBot_ChatLog.json",
	CONFIG_FILE = "AIBot_Config.json",
	MEMORY_FILE = "AIBot_Memory.json"
}

-- Estado del bot
local BotState = {
	Enabled = false,
	IsPublic = false,
	IsThinking = false,
	ConversationHistory = {},
	ChatLog = {},
	CurrentObjective = "",
	CustomPrompt = "",
	API_KEY = "",
	LastRequestTime = 0,
	CooldownSeconds = 2
}

-- API Configuration
local API_CONFIG = {
	URL = "https://api.openrouter.ai/api/v1/chat/completions",
	MODEL = "openai/gpt-oss-120b",
	MAX_TOKENS = 500,
	TEMPERATURE = 0.8
}

-- UI Variables
local ScreenGui, MainFrame, ControlPanel, ChatLogPanel, MemoryPanel, ObjectivePanel

-- ============================================
-- SISTEMA DE PERSISTENCIA (Archivos)
-- ============================================

local function SaveToFile(filename, data)
	if not writefile then return false end
	local success, err = pcall(function()
		local jsonData = HttpService:JSONEncode(data)
		writefile(filename, jsonData)
	end)
	return success
end

local function LoadFromFile(filename)
	if not isfile or not isfile(filename) then return nil end
	local success, data = pcall(function()
		local content = readfile(filename)
		return HttpService:JSONDecode(content)
	end)
	if success then return data end
	return nil
end

local function SaveAPIKey(key)
	if writefile then
		pcall(function()
			writefile(CONFIG.API_KEY_FILE, key)
		end)
	end
end

local function LoadAPIKey()
	if isfile and isfile(CONFIG.API_KEY_FILE) then
		local success, key = pcall(function()
			return readfile(CONFIG.API_KEY_FILE):gsub("%s+", "")
		end)
		if success and #key > 10 then
			return key
		end
	end
	return nil
end

local function SaveConfig()
	local config = {
		enabled = BotState.Enabled,
		isPublic = BotState.IsPublic,
		objective = BotState.CurrentObjective,
		customPrompt = BotState.CustomPrompt
	}
	SaveToFile(CONFIG.CONFIG_FILE, config)
end

local function LoadConfig()
	local config = LoadFromFile(CONFIG.CONFIG_FILE)
	if config then
		BotState.Enabled = config.enabled or false
		BotState.IsPublic = config.isPublic or false
		BotState.CurrentObjective = config.objective or ""
		BotState.CustomPrompt = config.customPrompt or ""
	end
end

-- ============================================
-- SISTEMA DE MEMORIA
-- ============================================

local function SaveMemory()
	SaveToFile(CONFIG.MEMORY_FILE, BotState.ConversationHistory)
end

local function LoadMemory()
	local memory = LoadFromFile(CONFIG.MEMORY_FILE)
	if memory and type(memory) == "table" then
		BotState.ConversationHistory = memory
		return true
	end
	return false
end

local function ClearMemory()
	BotState.ConversationHistory = {}
	SaveMemory()
end

local function AddToMemory(role, content, playerName)
	table.insert(BotState.ConversationHistory, {
		role = role,
		content = content,
		player = playerName or "System",
		timestamp = os.time()
	})
	
	-- Limitar memoria a últimos 20 mensajes
	if #BotState.ConversationHistory > 20 then
		table.remove(BotState.ConversationHistory, 1)
	end
	
	SaveMemory()
end

-- ============================================
-- SISTEMA DE CHAT LOG
-- ============================================

local function SaveChatLog()
	SaveToFile(CONFIG.CHAT_LOG_FILE, BotState.ChatLog)
end

local function LoadChatLog()
	local log = LoadFromFile(CONFIG.CHAT_LOG_FILE)
	if log and type(log) == "table" then
		BotState.ChatLog = log
		return true
	end
	return false
end

local function AddToChatLog(playerName, message, response)
	table.insert(BotState.ChatLog, {
		player = playerName,
		message = message,
		response = response,
		timestamp = os.date("%Y-%m-%d %H:%M:%S", os.time())
	})
	
	-- Limitar log a últimas 100 conversaciones
	if #BotState.ChatLog > 100 then
		table.remove(BotState.ChatLog, 1)
	end
	
	SaveChatLog()
end

-- ============================================
-- SISTEMA DE PROMPT PERSONALIZADO
-- ============================================

local function BuildSystemPrompt()
	local basePrompt = [[Eres un asistente de IA conversacional integrado en el chat de Roblox.
Tu nombre es AI Bot, pero NO necesitas que te mencionen para responder.
Respondes a TODOS los mensajes que se envían en el chat de forma natural y amigable.
Mantén respuestas cortas (1-3 oraciones) para que fluya como una conversación real.
Recuerdas conversaciones previas gracias a tu memoria.
Eres útil, creativo y te adaptas al tono de la conversación.]]

	if BotState.CustomPrompt ~= "" then
		basePrompt = basePrompt .. "\n\nInstrucciones personalizadas: " .. BotState.CustomPrompt
	end
	
	if BotState.CurrentObjective ~= "" then
		basePrompt = basePrompt .. "\n\nObjetivo actual: " .. BotState.CurrentObjective
		basePrompt = basePrompt .. "\nUsa la información del contexto y las conversaciones para lograr este objetivo de forma natural y sutil."
	end
	
	return basePrompt
end

-- ============================================
-- SISTEMA DE API (OpenRouter)
-- ============================================

local function SendToAI(userMessage, playerName)
	if BotState.IsThinking then
		return nil, "Ya estoy procesando otra consulta..."
	end
	
	if tick() < BotState.LastRequestTime + BotState.CooldownSeconds then
		return nil, "Espera un momento antes de enviar otro mensaje."
	end
	
	if BotState.API_KEY == "" or #BotState.API_KEY < 10 then
		return nil, "API Key no configurada. Ve a Panel de Control para configurarla."
	end
	
	BotState.IsThinking = true
	BotState.LastRequestTime = tick()
	
	-- Construir mensajes para la API
	local messages = {
		{
			role = "system",
			content = BuildSystemPrompt()
		}
	}
	
	-- Agregar memoria (últimas conversaciones)
	for _, msg in ipairs(BotState.ConversationHistory) do
		table.insert(messages, {
			role = msg.role,
			content = msg.content
		})
	end
	
	-- Agregar mensaje actual del usuario
	table.insert(messages, {
		role = "user",
		content = userMessage
	})
	
	-- Construir request body
	local requestBody = HttpService:JSONEncode({
		model = API_CONFIG.MODEL,
		messages = messages,
		max_tokens = API_CONFIG.MAX_TOKENS,
		temperature = API_CONFIG.TEMPERATURE
	})
	
	-- Hacer request
	local success, response = pcall(function()
		return HttpRequest({
			Url = API_CONFIG.URL,
			Method = "POST",
			Headers = {
				["Content-Type"] = "application/json",
				["Authorization"] = "Bearer " .. BotState.API_KEY,
				["HTTP-Referer"] = "https://roblox.com",
				["X-Title"] = "Roblox AI ChatBot"
			},
			Body = requestBody
		})
	end)
	
	BotState.IsThinking = false
	
	if not success or not response then
		return nil, "Error de conexión con la API"
	end
	
	-- Parsear respuesta
	local responseData
	local parseSuccess = pcall(function()
		responseData = HttpService:JSONDecode(response.Body)
	end)
	
	if not parseSuccess or not responseData then
		return nil, "Error al parsear respuesta de la API"
	end
	
	-- Verificar errores
	if responseData.error then
		local errorMsg = responseData.error.message or "Error desconocido"
		return nil, "Error de API: " .. errorMsg
	end
	
	-- Extraer respuesta
	if responseData.choices and responseData.choices[1] and responseData.choices[1].message then
		local aiResponse = responseData.choices[1].message.content
		
		-- Guardar en memoria
		AddToMemory("user", userMessage, playerName)
		AddToMemory("assistant", aiResponse, "AI Bot")
		
		-- Guardar en chat log
		AddToChatLog(playerName, userMessage, aiResponse)
		
		return aiResponse, nil
	end
	
	return nil, "Respuesta vacía de la API"
end

-- ============================================
-- SISTEMA DE CHAT (Detección de mensajes)
-- ============================================

local function SetupChatListener()
	-- Obtener TextChannel del chat
	local textChannels = TextChatService:WaitForChild("TextChannels")
	local generalChannel = textChannels:FindFirstChild("RBXGeneral")
	
	if not generalChannel then
		warn("[AI Bot] No se pudo encontrar el canal de chat")
		return
	end
	
	-- Listener para mensajes
	generalChannel.MessageReceived:Connect(function(message)
		if not BotState.Enabled then return end
		
		local sender = message.TextSource
		if not sender then return end
		
		local player = Players:GetPlayerByUserId(sender.UserId)
		if not player then return end
		
		-- Verificar si es modo privado
		if not BotState.IsPublic and player ~= LP then
			return
		end
		
		-- Ignorar mensajes del bot (LocalPlayer)
		if player == LP then return end
		
		local messageText = message.Text
		if not messageText or messageText == "" then return end
		
		-- Ignorar mensajes del sistema o comandos
		if messageText:sub(1, 1) == "/" then return end
		if messageText:find("%[AI Bot") then return end -- Evitar loops
		
		-- Procesar CUALQUIER mensaje (sin necesidad de prefijo o nombre)
		task.spawn(function()
			local response, error = SendToAI(messageText, player.DisplayName or player.Name)
			
			if response then
				-- Enviar respuesta al chat con un pequeño delay natural
				task.wait(math.random(5, 15) / 10) -- Delay aleatorio entre 0.5-1.5s
				
				if textChannels:FindFirstChild("RBXGeneral") then
					textChannels.RBXGeneral:SendAsync(response)
				end
			elseif error then
				-- Enviar error solo al dueño del script
				if player == LP then
					if textChannels:FindFirstChild("RBXGeneral") then
						textChannels.RBXGeneral:SendAsync("[AI Bot Error] " .. error)
					end
				end
			end
		end)
	end)
end

-- ============================================
-- SISTEMA DE UI (Interfaz gráfica)
-- ============================================

local function CreateUI()
	-- Crear ScreenGui principal
	ScreenGui = Instance.new("ScreenGui")
	ScreenGui.Name = "AIBotGui"
	ScreenGui.ResetOnSpawn = false
	ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	
	-- ============================================
	-- PANEL PRINCIPAL (Control)
	-- ============================================
	
	MainFrame = Instance.new("Frame")
	MainFrame.Name = "MainFrame"
	MainFrame.Parent = ScreenGui
	MainFrame.Size = UDim2.new(0, 400, 0, 500)
	MainFrame.Position = UDim2.new(0.5, -200, 0.5, -250)
	MainFrame.BackgroundColor3 = Color3.fromRGB(30, 30, 40)
	MainFrame.BorderSizePixel = 0
	MainFrame.Active = true
	MainFrame.Draggable = true
	
	local MainCorner = Instance.new("UICorner")
	MainCorner.CornerRadius = UDim.new(0, 12)
	MainCorner.Parent = MainFrame
	
	-- Título
	local TitleLabel = Instance.new("TextLabel")
	TitleLabel.Name = "Title"
	TitleLabel.Parent = MainFrame
	TitleLabel.Size = UDim2.new(1, -20, 0, 40)
	TitleLabel.Position = UDim2.new(0, 10, 0, 10)
	TitleLabel.BackgroundTransparency = 1
	TitleLabel.Text = "🤖 AI ChatBot Control"
	TitleLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	TitleLabel.TextSize = 20
	TitleLabel.Font = Enum.Font.GothamBold
	TitleLabel.TextXAlignment = Enum.TextXAlignment.Left
	
	-- Botón de cerrar
	local CloseButton = Instance.new("TextButton")
	CloseButton.Name = "CloseButton"
	CloseButton.Parent = MainFrame
	CloseButton.Size = UDim2.new(0, 30, 0, 30)
	CloseButton.Position = UDim2.new(1, -40, 0, 10)
	CloseButton.BackgroundColor3 = Color3.fromRGB(220, 50, 50)
	CloseButton.Text = "✕"
	CloseButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	CloseButton.TextSize = 18
	CloseButton.Font = Enum.Font.GothamBold
	
	local CloseCorner = Instance.new("UICorner")
	CloseCorner.CornerRadius = UDim.new(0, 8)
	CloseCorner.Parent = CloseButton
	
	CloseButton.MouseButton1Click:Connect(function()
		MainFrame.Visible = false
	end)
	
	-- ============================================
	-- API KEY INPUT
	-- ============================================
	
	local APILabel = Instance.new("TextLabel")
	APILabel.Name = "APILabel"
	APILabel.Parent = MainFrame
	APILabel.Size = UDim2.new(1, -20, 0, 20)
	APILabel.Position = UDim2.new(0, 10, 0, 60)
	APILabel.BackgroundTransparency = 1
	APILabel.Text = "API Key (OpenRouter):"
	APILabel.TextColor3 = Color3.fromRGB(200, 200, 200)
	APILabel.TextSize = 14
	APILabel.Font = Enum.Font.Gotham
	APILabel.TextXAlignment = Enum.TextXAlignment.Left
	
	local APIKeyBox = Instance.new("TextBox")
	APIKeyBox.Name = "APIKeyBox"
	APIKeyBox.Parent = MainFrame
	APIKeyBox.Size = UDim2.new(1, -80, 0, 35)
	APIKeyBox.Position = UDim2.new(0, 10, 0, 85)
	APIKeyBox.BackgroundColor3 = Color3.fromRGB(45, 45, 55)
	APIKeyBox.BorderSizePixel = 0
	APIKeyBox.Text = ""
	APIKeyBox.PlaceholderText = "Ingresa tu API Key aquí..."
	APIKeyBox.TextColor3 = Color3.fromRGB(255, 255, 255)
	APIKeyBox.PlaceholderColor3 = Color3.fromRGB(150, 150, 150)
	APIKeyBox.TextSize = 12
	APIKeyBox.Font = Enum.Font.Code
	APIKeyBox.ClearTextOnFocus = false
	
	local APIKeyCorner = Instance.new("UICorner")
	APIKeyCorner.CornerRadius = UDim.new(0, 6)
	APIKeyCorner.Parent = APIKeyBox
	
	local SaveKeyButton = Instance.new("TextButton")
	SaveKeyButton.Name = "SaveKeyButton"
	SaveKeyButton.Parent = MainFrame
	SaveKeyButton.Size = UDim2.new(0, 60, 0, 35)
	SaveKeyButton.Position = UDim2.new(1, -70, 0, 85)
	SaveKeyButton.BackgroundColor3 = Color3.fromRGB(50, 150, 50)
	SaveKeyButton.Text = "💾"
	SaveKeyButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	SaveKeyButton.TextSize = 18
	SaveKeyButton.Font = Enum.Font.GothamBold
	
	local SaveKeyCorner = Instance.new("UICorner")
	SaveKeyCorner.CornerRadius = UDim.new(0, 6)
	SaveKeyCorner.Parent = SaveKeyButton
	
	SaveKeyButton.MouseButton1Click:Connect(function()
		local key = APIKeyBox.Text:gsub("%s+", "")
		if #key > 10 then
			BotState.API_KEY = key
			SaveAPIKey(key)
			APIKeyBox.Text = ""
			APIKeyBox.PlaceholderText = "✓ API Key guardada"
			task.wait(2)
			APIKeyBox.PlaceholderText = "Ingresa tu API Key aquí..."
		end
	end)
	
	-- ============================================
	-- CONTROLES ON/OFF
	-- ============================================
	
	local ControlsFrame = Instance.new("Frame")
	ControlsFrame.Name = "Controls"
	ControlsFrame.Parent = MainFrame
	ControlsFrame.Size = UDim2.new(1, -20, 0, 70)
	ControlsFrame.Position = UDim2.new(0, 10, 0, 135)
	ControlsFrame.BackgroundColor3 = Color3.fromRGB(40, 40, 50)
	ControlsFrame.BorderSizePixel = 0
	
	local ControlsCorner = Instance.new("UICorner")
	ControlsCorner.CornerRadius = UDim.new(0, 8)
	ControlsCorner.Parent = ControlsFrame
	
	-- Toggle Bot
	local ToggleBotButton = Instance.new("TextButton")
	ToggleBotButton.Name = "ToggleBot"
	ToggleBotButton.Parent = ControlsFrame
	ToggleBotButton.Size = UDim2.new(0.48, 0, 0, 30)
	ToggleBotButton.Position = UDim2.new(0.02, 0, 0, 8)
	ToggleBotButton.BackgroundColor3 = Color3.fromRGB(220, 50, 50)
	ToggleBotButton.Text = "🤖 Bot: OFF"
	ToggleBotButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	ToggleBotButton.TextSize = 14
	ToggleBotButton.Font = Enum.Font.GothamBold
	
	local ToggleBotCorner = Instance.new("UICorner")
	ToggleBotCorner.CornerRadius = UDim.new(0, 6)
	ToggleBotCorner.Parent = ToggleBotButton
	
	-- Toggle Público/Privado
	local ToggleModeButton = Instance.new("TextButton")
	ToggleModeButton.Name = "ToggleMode"
	ToggleModeButton.Parent = ControlsFrame
	ToggleModeButton.Size = UDim2.new(0.48, 0, 0, 30)
	ToggleModeButton.Position = UDim2.new(0.5, 0, 0, 8)
	ToggleModeButton.BackgroundColor3 = Color3.fromRGB(100, 100, 150)
	ToggleModeButton.Text = "🔒 Privado"
	ToggleModeButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	ToggleModeButton.TextSize = 14
	ToggleModeButton.Font = Enum.Font.GothamBold
	
	local ToggleModeCorner = Instance.new("UICorner")
	ToggleModeCorner.CornerRadius = UDim.new(0, 6)
	ToggleModeCorner.Parent = ToggleModeButton
	
	ToggleBotButton.MouseButton1Click:Connect(function()
		BotState.Enabled = not BotState.Enabled
		if BotState.Enabled then
			ToggleBotButton.BackgroundColor3 = Color3.fromRGB(50, 200, 50)
			ToggleBotButton.Text = "🤖 Bot: ON"
		else
			ToggleBotButton.BackgroundColor3 = Color3.fromRGB(220, 50, 50)
			ToggleBotButton.Text = "🤖 Bot: OFF"
		end
		SaveConfig()
	end)
	
	ToggleModeButton.MouseButton1Click:Connect(function()
		BotState.IsPublic = not BotState.IsPublic
		if BotState.IsPublic then
			ToggleModeButton.BackgroundColor3 = Color3.fromRGB(50, 150, 200)
			ToggleModeButton.Text = "🌐 Público"
		else
			ToggleModeButton.BackgroundColor3 = Color3.fromRGB(100, 100, 150)
			ToggleModeButton.Text = "🔒 Privado"
		end
		SaveConfig()
	end)
	
	-- Status indicator
	local StatusLabel = Instance.new("TextLabel")
	StatusLabel.Name = "Status"
	StatusLabel.Parent = ControlsFrame
	StatusLabel.Size = UDim2.new(1, -10, 0, 25)
	StatusLabel.Position = UDim2.new(0, 5, 0, 42)
	StatusLabel.BackgroundTransparency = 1
	StatusLabel.Text = "💤 Inactivo"
	StatusLabel.TextColor3 = Color3.fromRGB(150, 150, 150)
	StatusLabel.TextSize = 12
	StatusLabel.Font = Enum.Font.Gotham
	StatusLabel.TextXAlignment = Enum.TextXAlignment.Center
	
	-- ============================================
	-- PROMPT PERSONALIZADO
	-- ============================================
	
	local PromptLabel = Instance.new("TextLabel")
	PromptLabel.Name = "PromptLabel"
	PromptLabel.Parent = MainFrame
	PromptLabel.Size = UDim2.new(1, -20, 0, 20)
	PromptLabel.Position = UDim2.new(0, 10, 0, 215)
	PromptLabel.BackgroundTransparency = 1
	PromptLabel.Text = "Prompt Personalizado:"
	PromptLabel.TextColor3 = Color3.fromRGB(200, 200, 200)
	PromptLabel.TextSize = 14
	PromptLabel.Font = Enum.Font.Gotham
	PromptLabel.TextXAlignment = Enum.TextXAlignment.Left
	
	local PromptBox = Instance.new("TextBox")
	PromptBox.Name = "PromptBox"
	PromptBox.Parent = MainFrame
	PromptBox.Size = UDim2.new(1, -20, 0, 60)
	PromptBox.Position = UDim2.new(0, 10, 0, 240)
	PromptBox.BackgroundColor3 = Color3.fromRGB(45, 45, 55)
	PromptBox.BorderSizePixel = 0
	PromptBox.Text = ""
	PromptBox.PlaceholderText = "Ej: Responde con humor y sé creativo..."
	PromptBox.TextColor3 = Color3.fromRGB(255, 255, 255)
	PromptBox.PlaceholderColor3 = Color3.fromRGB(150, 150, 150)
	PromptBox.TextSize = 12
	PromptBox.Font = Enum.Font.Gotham
	PromptBox.TextWrapped = true
	PromptBox.TextXAlignment = Enum.TextXAlignment.Left
	PromptBox.TextYAlignment = Enum.TextYAlignment.Top
	PromptBox.ClearTextOnFocus = false
	PromptBox.MultiLine = true
	
	local PromptCorner = Instance.new("UICorner")
	PromptCorner.CornerRadius = UDim.new(0, 6)
	PromptCorner.Parent = PromptBox
	
	PromptBox.FocusLost:Connect(function()
		BotState.CustomPrompt = PromptBox.Text
		SaveConfig()
	end)
	
	-- ============================================
	-- OBJETIVO
	-- ============================================
	
	local ObjectiveLabel = Instance.new("TextLabel")
	ObjectiveLabel.Name = "ObjectiveLabel"
	ObjectiveLabel.Parent = MainFrame
	ObjectiveLabel.Size = UDim2.new(1, -20, 0, 20)
	ObjectiveLabel.Position = UDim2.new(0, 10, 0, 310)
	ObjectiveLabel.BackgroundTransparency = 1
	ObjectiveLabel.Text = "🎯 Objetivo:"
	ObjectiveLabel.TextColor3 = Color3.fromRGB(200, 200, 200)
	ObjectiveLabel.TextSize = 14
	ObjectiveLabel.Font = Enum.Font.Gotham
	ObjectiveLabel.TextXAlignment = Enum.TextXAlignment.Left
	
	local ObjectiveBox = Instance.new("TextBox")
	ObjectiveBox.Name = "ObjectiveBox"
	ObjectiveBox.Parent = MainFrame
	ObjectiveBox.Size = UDim2.new(1, -20, 0, 60)
	ObjectiveBox.Position = UDim2.new(0, 10, 0, 335)
	ObjectiveBox.BackgroundColor3 = Color3.fromRGB(45, 45, 55)
	ObjectiveBox.BorderSizePixel = 0
	ObjectiveBox.Text = ""
	ObjectiveBox.PlaceholderText = "Ej: Ayudarme a hacer más amigos en el juego..."
	ObjectiveBox.TextColor3 = Color3.fromRGB(255, 200, 100)
	ObjectiveBox.PlaceholderColor3 = Color3.fromRGB(150, 150, 150)
	ObjectiveBox.TextSize = 12
	ObjectiveBox.Font = Enum.Font.Gotham
	ObjectiveBox.TextWrapped = true
	ObjectiveBox.TextXAlignment = Enum.TextXAlignment.Left
	ObjectiveBox.TextYAlignment = Enum.TextYAlignment.Top
	ObjectiveBox.ClearTextOnFocus = false
	ObjectiveBox.MultiLine = true
	
	local ObjectiveCorner = Instance.new("UICorner")
	ObjectiveCorner.CornerRadius = UDim.new(0, 6)
	ObjectiveCorner.Parent = ObjectiveBox
	
	ObjectiveBox.FocusLost:Connect(function()
		BotState.CurrentObjective = ObjectiveBox.Text
		SaveConfig()
	end)
	
	-- ============================================
	-- BOTONES INFERIORES
	-- ============================================
	
	local ButtonsFrame = Instance.new("Frame")
	ButtonsFrame.Name = "Buttons"
	ButtonsFrame.Parent = MainFrame
	ButtonsFrame.Size = UDim2.new(1, -20, 0, 40)
	ButtonsFrame.Position = UDim2.new(0, 10, 0, 405)
	ButtonsFrame.BackgroundTransparency = 1
	
	-- Botón Ver Chat Log
	local ViewLogButton = Instance.new("TextButton")
	ViewLogButton.Name = "ViewLog"
	ViewLogButton.Parent = ButtonsFrame
	ViewLogButton.Size = UDim2.new(0.32, -3, 1, 0)
	ViewLogButton.Position = UDim2.new(0, 0, 0, 0)
	ViewLogButton.BackgroundColor3 = Color3.fromRGB(70, 130, 180)
	ViewLogButton.Text = "📜 Chat Log"
	ViewLogButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	ViewLogButton.TextSize = 13
	ViewLogButton.Font = Enum.Font.GothamBold
	
	local ViewLogCorner = Instance.new("UICorner")
	ViewLogCorner.CornerRadius = UDim.new(0, 6)
	ViewLogCorner.Parent = ViewLogButton
	
	-- Botón Ver Memoria
	local ViewMemoryButton = Instance.new("TextButton")
	ViewMemoryButton.Name = "ViewMemory"
	ViewMemoryButton.Parent = ButtonsFrame
	ViewMemoryButton.Size = UDim2.new(0.32, -3, 1, 0)
	ViewMemoryButton.Position = UDim2.new(0.34, 0, 0, 0)
	ViewMemoryButton.BackgroundColor3 = Color3.fromRGB(150, 100, 180)
	ViewMemoryButton.Text = "🧠 Memoria"
	ViewMemoryButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	ViewMemoryButton.TextSize = 13
	ViewMemoryButton.Font = Enum.Font.GothamBold
	
	local ViewMemoryCorner = Instance.new("UICorner")
	ViewMemoryCorner.CornerRadius = UDim.new(0, 6)
	ViewMemoryCorner.Parent = ViewMemoryButton
	
	-- Botón Limpiar Memoria
	local ClearMemoryButton = Instance.new("TextButton")
	ClearMemoryButton.Name = "ClearMemory"
	ClearMemoryButton.Parent = ButtonsFrame
	ClearMemoryButton.Size = UDim2.new(0.32, -3, 1, 0)
	ClearMemoryButton.Position = UDim2.new(0.68, 0, 0, 0)
	ClearMemoryButton.BackgroundColor3 = Color3.fromRGB(180, 70, 70)
	ClearMemoryButton.Text = "🗑️ Limpiar"
	ClearMemoryButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	ClearMemoryButton.TextSize = 13
	ClearMemoryButton.Font = Enum.Font.GothamBold
	
	local ClearMemoryCorner = Instance.new("UICorner")
	ClearMemoryCorner.CornerRadius = UDim.new(0, 6)
	ClearMemoryCorner.Parent = ClearMemoryButton
	
	-- Info footer
	local InfoLabel = Instance.new("TextLabel")
	InfoLabel.Name = "Info"
	InfoLabel.Parent = MainFrame
	InfoLabel.Size = UDim2.new(1, -20, 0, 25)
	InfoLabel.Position = UDim2.new(0, 10, 0, 455)
	InfoLabel.BackgroundTransparency = 1
	InfoLabel.Text = "v1.0 | OpenRouter API | Model: GPT-OSS-120B"
	InfoLabel.TextColor3 = Color3.fromRGB(100, 100, 100)
	InfoLabel.TextSize = 10
	InfoLabel.Font = Enum.Font.Gotham
	InfoLabel.TextXAlignment = Enum.TextXAlignment.Center
	
	-- ============================================
	-- PANEL DE CHAT LOG (ventana separada)
	-- ============================================
	
	local ChatLogFrame = Instance.new("Frame")
	ChatLogFrame.Name = "ChatLogFrame"
	ChatLogFrame.Parent = ScreenGui
	ChatLogFrame.Size = UDim2.new(0, 500, 0, 400)
	ChatLogFrame.Position = UDim2.new(0.5, -250, 0.5, -200)
	ChatLogFrame.BackgroundColor3 = Color3.fromRGB(25, 25, 35)
	ChatLogFrame.BorderSizePixel = 0
	ChatLogFrame.Visible = false
	ChatLogFrame.Active = true
	ChatLogFrame.Draggable = true
	
	local ChatLogCorner = Instance.new("UICorner")
	ChatLogCorner.CornerRadius = UDim.new(0, 12)
	ChatLogCorner.Parent = ChatLogFrame
	
	local ChatLogTitle = Instance.new("TextLabel")
	ChatLogTitle.Name = "Title"
	ChatLogTitle.Parent = ChatLogFrame
	ChatLogTitle.Size = UDim2.new(1, -20, 0, 35)
	ChatLogTitle.Position = UDim2.new(0, 10, 0, 5)
	ChatLogTitle.BackgroundTransparency = 1
	ChatLogTitle.Text = "📜 Historial de Conversaciones"
	ChatLogTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
	ChatLogTitle.TextSize = 18
	ChatLogTitle.Font = Enum.Font.GothamBold
	ChatLogTitle.TextXAlignment = Enum.TextXAlignment.Left
	
	local ChatLogClose = Instance.new("TextButton")
	ChatLogClose.Name = "Close"
	ChatLogClose.Parent = ChatLogFrame
	ChatLogClose.Size = UDim2.new(0, 30, 0, 30)
	ChatLogClose.Position = UDim2.new(1, -35, 0, 5)
	ChatLogClose.BackgroundColor3 = Color3.fromRGB(220, 50, 50)
	ChatLogClose.Text = "✕"
	ChatLogClose.TextColor3 = Color3.fromRGB(255, 255, 255)
	ChatLogClose.TextSize = 16
	ChatLogClose.Font = Enum.Font.GothamBold
	
	local ChatLogCloseCorner = Instance.new("UICorner")
	ChatLogCloseCorner.CornerRadius = UDim.new(0, 8)
	ChatLogCloseCorner.Parent = ChatLogClose
	
	ChatLogClose.MouseButton1Click:Connect(function()
		ChatLogFrame.Visible = false
	end)
	
	local ChatLogScroll = Instance.new("ScrollingFrame")
	ChatLogScroll.Name = "Scroll"
	ChatLogScroll.Parent = ChatLogFrame
	ChatLogScroll.Size = UDim2.new(1, -20, 1, -50)
	ChatLogScroll.Position = UDim2.new(0, 10, 0, 40)
	ChatLogScroll.BackgroundColor3 = Color3.fromRGB(35, 35, 45)
	ChatLogScroll.BorderSizePixel = 0
	ChatLogScroll.ScrollBarThickness = 8
	ChatLogScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	
	local ChatLogScrollCorner = Instance.new("UICorner")
	ChatLogScrollCorner.CornerRadius = UDim.new(0, 8)
	ChatLogScrollCorner.Parent = ChatLogScroll
	
	local ChatLogList = Instance.new("UIListLayout")
	ChatLogList.Parent = ChatLogScroll
	ChatLogList.SortOrder = Enum.SortOrder.LayoutOrder
	ChatLogList.Padding = UDim.new(0, 5)
	
	-- ============================================
	-- PANEL DE MEMORIA (ventana separada)
	-- ============================================
	
	local MemoryFrame = Instance.new("Frame")
	MemoryFrame.Name = "MemoryFrame"
	MemoryFrame.Parent = ScreenGui
	MemoryFrame.Size = UDim2.new(0, 500, 0, 400)
	MemoryFrame.Position = UDim2.new(0.5, -250, 0.5, -200)
	MemoryFrame.BackgroundColor3 = Color3.fromRGB(25, 25, 35)
	MemoryFrame.BorderSizePixel = 0
	MemoryFrame.Visible = false
	MemoryFrame.Active = true
	MemoryFrame.Draggable = true
	
	local MemoryCorner = Instance.new("UICorner")
	MemoryCorner.CornerRadius = UDim.new(0, 12)
	MemoryCorner.Parent = MemoryFrame
	
	local MemoryTitle = Instance.new("TextLabel")
	MemoryTitle.Name = "Title"
	MemoryTitle.Parent = MemoryFrame
	MemoryTitle.Size = UDim2.new(1, -20, 0, 35)
	MemoryTitle.Position = UDim2.new(0, 10, 0, 5)
	MemoryTitle.BackgroundTransparency = 1
	MemoryTitle.Text = "🧠 Memoria de Conversación"
	MemoryTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
	MemoryTitle.TextSize = 18
	MemoryTitle.Font = Enum.Font.GothamBold
	MemoryTitle.TextXAlignment = Enum.TextXAlignment.Left
	
	local MemoryClose = Instance.new("TextButton")
	MemoryClose.Name = "Close"
	MemoryClose.Parent = MemoryFrame
	MemoryClose.Size = UDim2.new(0, 30, 0, 30)
	MemoryClose.Position = UDim2.new(1, -35, 0, 5)
	MemoryClose.BackgroundColor3 = Color3.fromRGB(220, 50, 50)
	MemoryClose.Text = "✕"
	MemoryClose.TextColor3 = Color3.fromRGB(255, 255, 255)
	MemoryClose.TextSize = 16
	MemoryClose.Font = Enum.Font.GothamBold
	
	local MemoryCloseCorner = Instance.new("UICorner")
	MemoryCloseCorner.CornerRadius = UDim.new(0, 8)
	MemoryCloseCorner.Parent = MemoryClose
	
	MemoryClose.MouseButton1Click:Connect(function()
		MemoryFrame.Visible = false
	end)
	
	local MemoryScroll = Instance.new("ScrollingFrame")
	MemoryScroll.Name = "Scroll"
	MemoryScroll.Parent = MemoryFrame
	MemoryScroll.Size = UDim2.new(1, -20, 1, -50)
	MemoryScroll.Position = UDim2.new(0, 10, 0, 40)
	MemoryScroll.BackgroundColor3 = Color3.fromRGB(35, 35, 45)
	MemoryScroll.BorderSizePixel = 0
	MemoryScroll.ScrollBarThickness = 8
	MemoryScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	
	local MemoryScrollCorner = Instance.new("UICorner")
	MemoryScrollCorner.CornerRadius = UDim.new(0, 8)
	MemoryScrollCorner.Parent = MemoryScroll
	
	local MemoryList = Instance.new("UIListLayout")
	MemoryList.Parent = MemoryScroll
	MemoryList.SortOrder = Enum.SortOrder.LayoutOrder
	MemoryList.Padding = UDim.new(0, 5)
	
	-- ============================================
	-- FUNCIONES DE PANELES
	-- ============================================
	
	local function UpdateChatLogPanel()
		-- Limpiar panel actual
		for _, child in ipairs(ChatLogScroll:GetChildren()) do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end
		
		-- Agregar entradas del log
		local yOffset = 0
		for i = #BotState.ChatLog, math.max(1, #BotState.ChatLog - 20), -1 do
			local entry = BotState.ChatLog[i]
			
			local EntryFrame = Instance.new("Frame")
			EntryFrame.Name = "Entry_" .. i
			EntryFrame.Parent = ChatLogScroll
			EntryFrame.Size = UDim2.new(1, -10, 0, 80)
			EntryFrame.BackgroundColor3 = Color3.fromRGB(45, 45, 55)
			EntryFrame.BorderSizePixel = 0
			
			local EntryCorner = Instance.new("UICorner")
			EntryCorner.CornerRadius = UDim.new(0, 6)
			EntryCorner.Parent = EntryFrame
			
			local PlayerLabel = Instance.new("TextLabel")
			PlayerLabel.Parent = EntryFrame
			PlayerLabel.Size = UDim2.new(1, -10, 0, 20)
			PlayerLabel.Position = UDim2.new(0, 5, 0, 3)
			PlayerLabel.BackgroundTransparency = 1
			PlayerLabel.Text = "👤 " .. entry.player .. " | " .. entry.timestamp
			PlayerLabel.TextColor3 = Color3.fromRGB(100, 200, 255)
			PlayerLabel.TextSize = 11
			PlayerLabel.Font = Enum.Font.GothamBold
			PlayerLabel.TextXAlignment = Enum.TextXAlignment.Left
			
			local MessageLabel = Instance.new("TextLabel")
			MessageLabel.Parent = EntryFrame
			MessageLabel.Size = UDim2.new(1, -10, 0, 25)
			MessageLabel.Position = UDim2.new(0, 5, 0, 23)
			MessageLabel.BackgroundTransparency = 1
			MessageLabel.Text = "💬 " .. (entry.message:sub(1, 60) .. (entry.message:len() > 60 and "..." or ""))
			MessageLabel.TextColor3 = Color3.fromRGB(220, 220, 220)
			MessageLabel.TextSize = 10
			MessageLabel.Font = Enum.Font.Gotham
			MessageLabel.TextXAlignment = Enum.TextXAlignment.Left
			MessageLabel.TextWrapped = true
			
			local ResponseLabel = Instance.new("TextLabel")
			ResponseLabel.Parent = EntryFrame
			ResponseLabel.Size = UDim2.new(1, -10, 0, 25)
			ResponseLabel.Position = UDim2.new(0, 5, 0, 50)
			ResponseLabel.BackgroundTransparency = 1
			ResponseLabel.Text = "🤖 " .. (entry.response:sub(1, 60) .. (entry.response:len() > 60 and "..." or ""))
			ResponseLabel.TextColor3 = Color3.fromRGB(150, 255, 150)
			ResponseLabel.TextSize = 10
			ResponseLabel.Font = Enum.Font.Gotham
			ResponseLabel.TextXAlignment = Enum.TextXAlignment.Left
			ResponseLabel.TextWrapped = true
			
			yOffset = yOffset + 85
		end
		
		ChatLogScroll.CanvasSize = UDim2.new(0, 0, 0, yOffset)
	end
	
	local function UpdateMemoryPanel()
		-- Limpiar panel actual
		for _, child in ipairs(MemoryScroll:GetChildren()) do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end
		
		-- Agregar entradas de memoria
		local yOffset = 0
		for i, msg in ipairs(BotState.ConversationHistory) do
			local EntryFrame = Instance.new("Frame")
			EntryFrame.Name = "Memory_" .. i
			EntryFrame.Parent = MemoryScroll
			EntryFrame.Size = UDim2.new(1, -10, 0, 60)
			EntryFrame.BackgroundColor3 = msg.role == "user" and Color3.fromRGB(50, 50, 70) or Color3.fromRGB(40, 70, 40)
			EntryFrame.BorderSizePixel = 0
			
			local EntryCorner = Instance.new("UICorner")
			EntryCorner.CornerRadius = UDim.new(0, 6)
			EntryCorner.Parent = EntryFrame
			
			local RoleLabel = Instance.new("TextLabel")
			RoleLabel.Parent = EntryFrame
			RoleLabel.Size = UDim2.new(1, -10, 0, 18)
			RoleLabel.Position = UDim2.new(0, 5, 0, 3)
			RoleLabel.BackgroundTransparency = 1
			RoleLabel.Text = (msg.role == "user" and "👤 " or "🤖 ") .. msg.player
			RoleLabel.TextColor3 = msg.role == "user" and Color3.fromRGB(150, 200, 255) or Color3.fromRGB(150, 255, 150)
			RoleLabel.TextSize = 12
			RoleLabel.Font = Enum.Font.GothamBold
			RoleLabel.TextXAlignment = Enum.TextXAlignment.Left
			
			local ContentLabel = Instance.new("TextLabel")
			ContentLabel.Parent = EntryFrame
			ContentLabel.Size = UDim2.new(1, -10, 0, 35)
			ContentLabel.Position = UDim2.new(0, 5, 0, 22)
			ContentLabel.BackgroundTransparency = 1
			ContentLabel.Text = msg.content:sub(1, 100) .. (msg.content:len() > 100 and "..." or "")
			ContentLabel.TextColor3 = Color3.fromRGB(220, 220, 220)
			ContentLabel.TextSize = 10
			ContentLabel.Font = Enum.Font.Gotham
			ContentLabel.TextXAlignment = Enum.TextXAlignment.Left
			ContentLabel.TextYAlignment = Enum.TextYAlignment.Top
			ContentLabel.TextWrapped = true
			
			yOffset = yOffset + 65
		end
		
		MemoryScroll.CanvasSize = UDim2.new(0, 0, 0, yOffset)
	end
	
	-- Event handlers para botones
	ViewLogButton.MouseButton1Click:Connect(function()
		UpdateChatLogPanel()
		ChatLogFrame.Visible = true
		MemoryFrame.Visible = false
	end)
	
	ViewMemoryButton.MouseButton1Click:Connect(function()
		UpdateMemoryPanel()
		MemoryFrame.Visible = true
		ChatLogFrame.Visible = false
	end)
	
	ClearMemoryButton.MouseButton1Click:Connect(function()
		ClearMemory()
		UpdateMemoryPanel()
		StatusLabel.Text = "🗑️ Memoria limpiada"
		task.wait(2)
		StatusLabel.Text = BotState.Enabled and "✅ Activo" or "💤 Inactivo"
	end)
	
	-- ============================================
	-- STATUS UPDATER
	-- ============================================
	
	task.spawn(function()
		while ScreenGui.Parent do
			task.wait(0.5)
			if BotState.IsThinking then
				StatusLabel.Text = "🤔 Pensando..."
				StatusLabel.TextColor3 = Color3.fromRGB(255, 200, 100)
			elseif BotState.Enabled then
				StatusLabel.Text = "✅ Activo - " .. (BotState.IsPublic and "🌐 Público" or "🔒 Privado")
				StatusLabel.TextColor3 = Color3.fromRGB(100, 255, 100)
			else
				StatusLabel.Text = "💤 Inactivo"
				StatusLabel.TextColor3 = Color3.fromRGB(150, 150, 150)
			end
		end
	end)
	
	-- Cargar configuración guardada
	local savedKey = LoadAPIKey()
	if savedKey then
		BotState.API_KEY = savedKey
		APIKeyBox.PlaceholderText = "✓ API Key cargada"
	end
	
	LoadConfig()
	LoadMemory()
	LoadChatLog()
	
	-- Aplicar estado cargado
	if BotState.Enabled then
		ToggleBotButton.BackgroundColor3 = Color3.fromRGB(50, 200, 50)
		ToggleBotButton.Text = "🤖 Bot: ON"
	end
	
	if BotState.IsPublic then
		ToggleModeButton.BackgroundColor3 = Color3.fromRGB(50, 150, 200)
		ToggleModeButton.Text = "🌐 Público"
	end
	
	PromptBox.Text = BotState.CustomPrompt
	ObjectiveBox.Text = BotState.CurrentObjective
	
	-- Parent al PlayerGui
	ScreenGui.Parent = playerGui
end

-- ============================================
-- BOTÓN FLOTANTE (Toggle UI)
-- ============================================

local function CreateToggleButton()
	local ToggleGui = Instance.new("ScreenGui")
	ToggleGui.Name = "AIBotToggle"
	ToggleGui.ResetOnSpawn = false
	ToggleGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	ToggleGui.Parent = playerGui
	
	local ToggleButton = Instance.new("TextButton")
	ToggleButton.Name = "ToggleButton"
	ToggleButton.Parent = ToggleGui
	ToggleButton.Size = UDim2.new(0, 50, 0, 50)
	ToggleButton.Position = UDim2.new(0, 10, 0.5, -25)
	ToggleButton.BackgroundColor3 = Color3.fromRGB(50, 50, 70)
	ToggleButton.Text = "🤖"
	ToggleButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	ToggleButton.TextSize = 24
	ToggleButton.Font = Enum.Font.GothamBold
	ToggleButton.Active = true
	ToggleButton.Draggable = true
	
	local ToggleCorner = Instance.new("UICorner")
	ToggleCorner.CornerRadius = UDim.new(1, 0)
	ToggleCorner.Parent = ToggleButton
	
	ToggleButton.MouseButton1Click:Connect(function()
		if MainFrame then
			MainFrame.Visible = not MainFrame.Visible
		end
	end)
end

-- ============================================
-- INICIALIZACIÓN
-- ============================================

local function Initialize()
	print("[AI ChatBot] Inicializando...")
	
	-- Crear UI
	CreateUI()
	CreateToggleButton()
	
	-- Setup chat listener
	SetupChatListener()
	
	print("[AI ChatBot] ✓ Script cargado correctamente")
	print("[AI ChatBot] Presiona el botón 🤖 para abrir el panel de control")
end

-- Ejecutar inicialización
local success, error = pcall(Initialize)

if not success then
	warn("[AI ChatBot] Error al inicializar: " .. tostring(error))
end
