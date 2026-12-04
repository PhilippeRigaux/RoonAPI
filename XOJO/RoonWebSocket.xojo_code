#tag Class
Protected Class RoonWebSocket
Inherits M_WebSocket.WebSocket_MTC
	#tag CompatibilityFlags = ( TargetConsole and ( Target32Bit or Target64Bit ) ) or ( TargetWeb and ( Target32Bit or Target64Bit ) ) or ( TargetDesktop and ( Target32Bit or Target64Bit ) ) or ( TargetIOS and ( Target64Bit ) ) or ( TargetAndroid and ( Target64Bit ) )
	#tag Event
		Sub Connected()
		  System.DebugLog("RoonWebSocket: Connected successfully")
		  System.DebugLog("RoonWebSocket: AcceptedProtocol = '" + AcceptedProtocol + "'")
		  System.DebugLog("RoonWebSocket: State = " + Str(State))
		  
		  ' Arrêter le timer de timeout
		  If ConnectionTimer <> Nil Then
		    ConnectionTimer.RunMode = Timer.RunModes.Off
		    ConnectionTimer = Nil
		  End If
		  
		  RaiseEvent Connected()
		End Sub
	#tag EndEvent

	#tag Event
		Sub DataAvailable(data As String)
		  System.DebugLog("RoonWebSocket: Received raw data (" + Str(data.Len) + " chars): " + data)
		  If data.Len = 0 Then
		    System.DebugLog("RoonWebSocket: Empty data received")
		    Return
		  End If
		  
		  Try
		    ParseMooMessage(data)
		  Catch e As RuntimeException
		    System.DebugLog("RoonWebSocket: Failed to parse MOO message: " + e.Message)
		    RaiseEvent ErrorOccurred("Failed to parse message: " + e.Message)
		  End Try
		End Sub
	#tag EndEvent

	#tag Event
		Sub Disconnected()
		  System.DebugLog("RoonWebSocket: Disconnected")
		  RaiseEvent Disconnected()
		End Sub
	#tag EndEvent

	#tag Event
		Sub Error(message As String)
		  System.DebugLog("RoonWebSocket: Error occurred - " + message)
		  System.DebugLog("RoonWebSocket: Last error code: " + Str(LastErrorCode))
		  RaiseEvent ErrorOccurred(message)
		End Sub
	#tag EndEvent


	#tag Method, Flags = &h0
		Sub Connect(host As String, port As Integer)
		  ServerHost = host
		  ServerPort = port
		  
		  ' Roon utilise l'endpoint /api sur le port HTTP
		  Dim url As String = "ws://" + host + ":" + Str(port) + "/api"
		  
		  ' Ajouter l'Origin comme Python
		  Origin = "http://" + host + ":" + Str(port)
		  
		  ReDim RequestProtocols(-1)  // Aucun protocole spécifique
		  
		  System.DebugLog("RoonWebSocket: Connecting to " + url)
		  System.DebugLog("RoonWebSocket: No specific protocol requested")
		  
		  Super.Connect(url.ToText)
		  
		  ' Démarrer un timer pour détecter les timeouts
		  If ConnectionTimer = Nil Then
		    ConnectionTimer = New Timer
		    ConnectionTimer.Period = 10000  ' 10 secondes
		    ConnectionTimer.RunMode = Timer.RunModes.Single
		    AddHandler ConnectionTimer.Action, AddressOf HandleConnectionTimeout
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub Constructor()
		  Super.Constructor
		  MessageQueue = New Dictionary
		  RequestId = 10
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub Disconnect()
		  Super.Disconnect()
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function GetNextRequestId() As Integer
		  RequestId = RequestId + 1
		  Return RequestId
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleConnectionTimeout(sender As Timer)
		  System.DebugLog("RoonWebSocket: Connection timeout after 10 seconds")
		  RaiseEvent ErrorOccurred("Connection timeout")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ParseMooMessage(data As String)
		  Dim lines() As String = data.Split(EndOfLine)
		  If lines.Count = 0 Then Return
		  
		  Dim header As String = lines(0)
		  Dim body As String = ""
		  Dim requestId As Integer = -1
		  
		  System.DebugLog("RoonWebSocket: MOO Header: " + header)
		  
		  ' Parse request ID and other headers
		  For i As Integer = 1 To lines.Count - 1
		    Dim line As String = lines(i)
		    If line.BeginsWith("Request-Id: ") Then
		      requestId = Val(line.Mid(13))
		    ElseIf line = "" Then
		      ' Empty line indicates start of body
		      If i + 1 <= lines.Count - 1 Then
		        Dim bodyLines() As String
		        For j As Integer = i + 1 To lines.Count - 1
		          bodyLines.Add(lines(j))
		        Next
		        body = Join(bodyLines, EndOfLine)
		      End If
		      Exit For i
		    End If
		  Next
		  
		  System.DebugLog("RoonWebSocket: MOO Body: " + body)
		  
		  ' Create message dictionary
		  Dim message As New Dictionary
		  message.Value("header") = header
		  message.Value("request_id") = requestId
		  
		  ' Parse JSON body if present
		  If body <> "" And body.InStr("{") > 0 Then
		    Try
		      Dim json As New JSONItem(body)
		      Dim keys() As String = json.Names
		      For Each key As String In keys
		        message.Value(key) = json.Value(key)
		      Next
		    Catch e As RuntimeException
		      System.DebugLog("RoonWebSocket: Failed to parse JSON body: " + e.Message)
		    End Try
		  End If
		  
		  ' Check for specific message types
		  If header.InStr("Registered") > 0 Then
		    message.Value("message_type") = "registered"
		    System.DebugLog("RoonWebSocket: Registration response received")
		  ElseIf header.InStr("com.roonlabs.ping") > 0 Then
		    message.Value("message_type") = "ping"
		    ' Respond to ping
		    SendMooComplete(requestId, "Success")
		    Return
		  End If
		  
		  RaiseEvent MessageReceived(message)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SendMessage(message As Dictionary)
		  ' Convert dictionary to MOO/1 format for transport commands
		  If message.HasKey("service") And message.HasKey("command") Then
		    Dim command As String = message.Value("service") + "/" + message.Value("command")
		    
		    ' Remove service and command from body
		    Dim body As New Dictionary
		    For Each key As Variant In message.Keys
		      If key.StringValue <> "service" And key.StringValue <> "command" Then
		        body.Value(key) = message.Value(key)
		      End If
		    Next
		    
		    SendMooRequest(command, body)
		  Else
		    System.DebugLog("RoonWebSocket: Invalid message format for SendMessage")
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SendMooComplete(requestId As Integer, status As String, body As Dictionary = Nil)
		  If State <> M_WebSocket.WebSocket_MTC.States.Connected Then
		    RaiseEvent ErrorOccurred("Not connected to Roon server")
		    Return
		  End If
		  
		  Try
		    Dim msg As String
		    
		    If body = Nil Then
		      msg = "MOO/1 COMPLETE " + status + Chr(10) + _
		      "Request-Id: " + Str(requestId) + Chr(10) + Chr(10)
		    Else
		      Dim json As New JSONItem
		      For Each key As Variant In body.Keys
		        json.Value(key.StringValue) = body.Value(key)
		      Next
		      
		      Dim jsonBody As String = json.ToString
		      
		      msg = "MOO/1 COMPLETE " + status + Chr(10) + _
		      "Request-Id: " + Str(requestId) + Chr(10) + _
		      "Content-Length: " + Str(jsonBody.LenB) + Chr(10) + _
		      "Content-Type: application/json" + Chr(10) + Chr(10) + _
		      jsonBody
		    End If
		    
		    ' Force BINARY frame comme Python (encoding = nil)
		    msg = msg.DefineEncoding(Nil)
		    
		    System.DebugLog("RoonWebSocket: Sending MOO/1 complete: " + msg)
		    Super.Write(msg)
		    
		  Catch e As RuntimeException
		    RaiseEvent ErrorOccurred("Failed to send complete message: " + e.Message)
		  End Try
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SendMooRequest(command As String, body As Dictionary = Nil)
		  If State <> M_WebSocket.WebSocket_MTC.States.Connected Then
		    RaiseEvent ErrorOccurred("Not connected to Roon server")
		    Return
		  End If
		  
		  Dim requestId As Integer = GetNextRequestId()
		  
		  Try
		    Dim msg As String
		    
		    If body = Nil Then
		      ' Simple request without body - utilise LF comme Python
		      msg = "MOO/1 REQUEST " + command + Chr(10) + _
		      "Request-Id: " + Str(requestId) + Chr(10) + Chr(10)
		    Else
		      ' Request with JSON body - utilise LF comme Python
		      Dim json As New JSONItem
		      For Each key As Variant In body.Keys
		        json.Value(key.StringValue) = body.Value(key)
		      Next
		      
		      Dim jsonBody As String = json.ToString
		      
		      msg = "MOO/1 REQUEST " + command + Chr(10) + _
		      "Request-Id: " + Str(requestId) + Chr(10) + _
		      "Content-Length: " + Str(jsonBody.LenB) + Chr(10) + _
		      "Content-Type: application/json" + Chr(10) + Chr(10) + _
		      jsonBody
		    End If
		    
		    ' Force BINARY frame comme Python (encoding = nil)
		    msg = msg.DefineEncoding(Nil)
		    
		    System.DebugLog("RoonWebSocket: Sending MOO/1 message: " + msg)
		    System.DebugLog("RoonWebSocket: Message length: " + Str(msg.LenB) + " bytes")
		    System.DebugLog("RoonWebSocket: Message encoding: " + If(msg.Encoding = Nil, "nil (BINARY)", "UTF8 (TEXT)"))
		    Super.Write(msg)
		    System.DebugLog("RoonWebSocket: Message sent via WebSocket")
		    
		  Catch e As RuntimeException
		    RaiseEvent ErrorOccurred("Failed to send message: " + e.Message)
		  End Try
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function SendRequest(service As String, endpoint As String, params As Dictionary = Nil) As Integer
		  Dim reqId As Integer = GetNextRequestId()
		  
		  ' For subscriptions and other requests
		  Dim command As String = service
		  If endpoint <> "" Then
		    command = command + "/" + endpoint
		  End If
		  
		  System.DebugLog("RoonWebSocket: SendRequest - command: " + command + ", request_id: " + Str(reqId))
		  
		  SendMooRequest(command, params)
		  Return reqId
		End Function
	#tag EndMethod


	#tag Hook, Flags = &h0
		Event Connected()
	#tag EndHook

	#tag Hook, Flags = &h0
		Event Disconnected()
	#tag EndHook

	#tag Hook, Flags = &h0
		Event ErrorOccurred(errorMessage As String)
	#tag EndHook

	#tag Hook, Flags = &h0
		Event MessageReceived(message As Dictionary)
	#tag EndHook


	#tag Property, Flags = &h21
		Private ConnectionTimer As Timer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private MessageQueue As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private RequestId As Integer
	#tag EndProperty

	#tag Property, Flags = &h0
		ServerHost As String
	#tag EndProperty

	#tag Property, Flags = &h0
		ServerPort As Integer
	#tag EndProperty


	#tag ViewBehavior
		#tag ViewProperty
			Name="SSLConnectionType"
			Visible=true
			Group="Behavior"
			InitialValue="3"
			Type="SSLConnectionTypes"
			EditorType="Enum"
			#tag EnumValues
				"1 - SSLv23"
				"3 - TLSv1"
				"4 - TLSv11"
				"5 - TLSv12"
			#tag EndEnumValues
		#tag EndViewProperty
		#tag ViewProperty
			Name="SSLEnabled"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Boolean"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Address"
			Visible=true
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Port"
			Visible=true
			Group="Behavior"
			InitialValue="0"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="SSLConnected"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Boolean"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="SSLConnecting"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Boolean"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="BytesAvailable"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="BytesLeftToSend"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="LastErrorCode"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="AcceptedProtocol"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType="MultiLineEditor"
		#tag EndViewProperty
		#tag ViewProperty
			Name="CertificatePassword"
			Visible=true
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType="MultiLineEditor"
		#tag EndViewProperty
		#tag ViewProperty
			Name="ContentLimit"
			Visible=true
			Group="Behavior"
			InitialValue="&h7FFF"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Origin"
			Visible=true
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType="MultiLineEditor"
		#tag EndViewProperty
		#tag ViewProperty
			Name="State"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="States"
			EditorType="Enum"
			#tag EnumValues
				"0 - Disconnected"
				"1 - Connecting"
				"2 - Connected"
				"3 - Disconnecting"
			#tag EndEnumValues
		#tag EndViewProperty
		#tag ViewProperty
			Name="Name"
			Visible=true
			Group="ID"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Index"
			Visible=true
			Group="ID"
			InitialValue="-2147483648"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Super"
			Visible=true
			Group="ID"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="ServerHost"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType="MultiLineEditor"
		#tag EndViewProperty
		#tag ViewProperty
			Name="ServerPort"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
	#tag EndViewBehavior
End Class
#tag EndClass
