#tag Class
Protected Class RoonAPI
	#tag Method, Flags = &h0
		Sub Connect()
		  If Host = "" Then
		    RaiseEvent Error("No host specified. Use discovery or provide server address.")
		    Return
		  End If
		  
		  If Socket <> Nil And Socket.State = M_WebSocket.WebSocket_MTC.States.Connected Then
		    Socket.Disconnect
		  End If
		  
		  Socket = New RoonWebSocket
		  AddHandler Socket.Connected, AddressOf HandleSocketConnected
		  AddHandler Socket.MessageReceived, AddressOf HandleMessageReceived
		  AddHandler Socket.ErrorOccurred, AddressOf HandleSocketError
		  AddHandler Socket.Disconnected, AddressOf HandleSocketDisconnected
		  
		  Socket.Connect(Host, Port)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub Constructor(appInfo As Dictionary, token As String = "", server As String = "")
		  Self.AppInfo = appInfo
		  Self.Token = token
		  Self.Host = server
		  Self.Port = 9330
		  
		  Zones = New Dictionary
		  Outputs = New Dictionary
		  StateCallbacks = New Dictionary
		  VolumeControls = New Dictionary
		  
		  IsReady = False
		  IsExiting = False
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub Disconnect()
		  IsExiting = True
		  
		  If Socket <> Nil And Socket.State = M_WebSocket.WebSocket_MTC.States.Connected Then
		    Socket.Disconnect
		  End If
		  
		  IsReady = False
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub GetAllOutputs()
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  ' Request all outputs, not just subscribe to changes
		  Dim requestId As Integer = Socket.SendRequest(RoonAPIModule.kServiceTransport, "get_outputs", Nil)
		  System.DebugLog("RoonAPI: Requesting all outputs, request_id: " + Str(requestId))
		  #Pragma Unused requestId
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub GetAllZones()
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  ' Request all zones, not just subscribe to changes
		  Dim requestId As Integer = Socket.SendRequest(RoonAPIModule.kServiceTransport, "get_zones", Nil)
		  System.DebugLog("RoonAPI: Requesting all zones, request_id: " + Str(requestId))
		  #Pragma Unused requestId
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetImageURL(imageKey As String, width As Integer, height As Integer, scale As String = "fit") As String
		  If Host = "" Or imageKey = "" Then Return ""
		  
		  ' Build HTTP URL for image as per Python API
		  Dim imageURL As String = "http://" + Host + ":" + Str(Port) + "/api/image/" + imageKey + "?scale=" + scale + "&width=" + Str(width) + "&height=" + Str(height)
		  
		  System.DebugLog("RoonAPI: Generated image URL: " + imageURL)
		  Return imageURL
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetOutputByName(outputName As String) As Dictionary
		  For Each key As Variant In Outputs.Keys
		    Dim output As Dictionary = Outputs.Value(key)
		    If output.HasKey("display_name") And output.Value("display_name") = outputName Then
		      Return output
		    End If
		  Next
		  
		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetZoneByName(zoneName As String) As Dictionary
		  For Each key As Variant In Zones.Keys
		    Dim zone As Dictionary = Zones.Value(key)
		    If zone.HasKey("display_name") And zone.Value("display_name") = zoneName Then
		      Return zone
		    End If
		  Next
		  
		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleMessageReceived(sender As RoonWebSocket, message As Dictionary)
		  ' Log received message keys
		  Dim keysList() As String
		  For Each key As Variant In message.Keys
		    keysList.Append(key.StringValue)
		  Next
		  System.DebugLog("RoonAPI: Received message with keys: " + Join(keysList, ", "))
		  
		  ' Log request_id if present to track responses
		  If message.HasKey("request_id") Then
		    System.DebugLog("RoonAPI: Message request_id: " + message.Value("request_id").StringValue)
		  End If
		  
		  ' Handle subscription messages first
		  If message.HasKey("subscription_key") Then
		    Dim subscriptionKey As String = message.Value("subscription_key")
		    If subscriptionKey = "zones" Then
		      HandleZonesChanged(message)
		    ElseIf subscriptionKey = "outputs" Then
		      HandleOutputsChanged(message)
		    End If
		    Return
		  End If
		  
		  ' Handle direct zone/output data
		  If message.HasKey("zones") Then
		    HandleZonesChanged(message)
		    Return
		  End If
		  
		  If message.HasKey("outputs") Then
		    HandleOutputsChanged(message)
		    Return
		  End If
		  
		  ' Handle output changes
		  If message.HasKey("outputs_changed") Then
		    System.DebugLog("RoonAPI: outputs_changed received")
		    ' Treat outputs_changed same as outputs
		    Dim modifiedMessage As New Dictionary
		    modifiedMessage.Value("outputs") = message.Value("outputs_changed")
		    If message.HasKey("outputs_removed") Then
		      modifiedMessage.Value("outputs_removed") = message.Value("outputs_removed")
		    End If
		    HandleOutputsChanged(modifiedMessage)
		    Return
		  End If
		  
		  ' Handle registration response
		  If message.HasKey("message_type") And message.Value("message_type") = "registered" Then
		    System.DebugLog("RoonAPI: Registration response received")
		    HandleRegisterSuccess(message)
		    Return
		  End If
		  
		  ' Handle registry responses (legacy format)
		  If message.HasKey("service") Then
		    Dim service As String = message.Value("service")
		    System.DebugLog("RoonAPI: Message from service: " + service)
		    If service = RoonAPIModule.kServiceRegistry Then
		      If message.HasKey("endpoint") And message.Value("endpoint") = "register" Then
		        System.DebugLog("RoonAPI: Registry register response received")
		        If message.HasKey("body") Then
		          System.DebugLog("RoonAPI: Registration successful")
		          HandleRegisterSuccess(message.Value("body"))
		        Else
		          System.DebugLog("RoonAPI: Registration failed")
		          HandleRegisterFailure(message)
		        End If
		      End If
		    End If
		  End If
		  
		  ' Handle zone changes
		  If message.HasKey("zones_changed") Then
		    HandleZonesChanged(message)
		    Return
		  End If
		  
		  ' Handle zone seek changes  
		  If message.HasKey("zones_seek_changed") Then
		    HandleZonesSeekChanged(message)
		    Return
		  End If
		  
		  
		  ' Log unhandled messages for debugging
		  System.DebugLog("RoonAPI: Unhandled message type with keys: " + Join(keysList, ", "))
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleOutputsChanged(message As Dictionary)
		  ' Handle both "outputs" (initial subscription) and "outputs_changed" (updates)
		  Dim outputsKey As String = ""
		  If message.HasKey("outputs") Then
		    outputsKey = "outputs"
		  ElseIf message.HasKey("outputs_changed") Then
		    outputsKey = "outputs_changed"
		  End If
		  
		  If outputsKey <> "" Then
		    System.DebugLog("RoonAPI: Processing " + outputsKey + " data - calling HandleOutputsChanged")
		    Dim outputsArray As Variant = message.Value(outputsKey)
		    
		    ' Check if it's already a JSONItem array
		    If outputsArray IsA JSONItem Then
		      Dim jsonArray As JSONItem = outputsArray
		      For i As Integer = 0 To jsonArray.Count - 1
		        Try
		          Dim outputJson As JSONItem = jsonArray.Child(i)
		          Dim outputDict As New Dictionary
		          
		          ' Convert JSONItem to Dictionary (recursively for nested objects)
		          Dim keys() As String = outputJson.Names
		          For Each key As String In keys
		            Dim value As Variant = outputJson.Value(key)
		            ' Keep nested JSONItems as-is (they'll be handled later)
		            outputDict.Value(key) = value
		          Next
		          
		          ' Log volume info if present
		          If outputJson.HasName("volume") Then
		            Dim volumeJson As JSONItem = outputJson.Child("volume")
		            System.DebugLog("RoonAPI: Output has volume - value: " + Str(volumeJson.Value("value")) + ", is_muted: " + Str(volumeJson.Value("is_muted")))
		            ' Store volume as JSONItem for now
		            outputDict.Value("volume") = volumeJson
		          End If
		          
		          If outputDict.HasKey("output_id") Then
		            Outputs.Value(outputDict.Value("output_id")) = outputDict
		            System.DebugLog("RoonAPI: Added output: " + outputDict.Value("output_id").StringValue)
		          End If
		        Catch e As RuntimeException
		          System.DebugLog("RoonAPI: Error processing output " + Str(i) + ": " + e.Message)
		        End Try
		      Next
		    End If
		  End If
		  
		  If message.HasKey("outputs_removed") Then
		    Dim removedArray As Variant = message.Value("outputs_removed")
		    Try
		      Dim removedArr() As Variant = removedArray
		      For Each removedItem As Variant In removedArr
		        Dim outputId As String = removedItem.StringValue
		        If Outputs.HasKey(outputId) Then
		          Outputs.Remove(outputId)
		        End If
		      Next
		    Catch
		      ' Ignore type conversion errors
		    End Try
		  End If
		  
		  ' Update current volume properties if we have a current output
		  If CurrentOutputId <> "" Then
		    UpdateCurrentVolumeFromOutput(CurrentOutputId)
		  End If
		  
		  System.DebugLog("RoonAPI: About to raise OutputsChanged event")
		  RaiseEvent OutputsChanged
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleRegisterFailure(message As Dictionary)
		  Dim reason As String = "Unknown error"
		  If message.HasKey("reason") Then
		    reason = message.Value("reason")
		  End If
		  
		  RaiseEvent Error("Registration failed: " + reason)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleRegisterSuccess(registerData As Dictionary)
		  If registerData.HasKey("token") Then
		    Token = registerData.Value("token")
		  End If
		  
		  If registerData.HasKey("core_id") Then
		    CoreId = registerData.Value("core_id")
		  End If
		  
		  If registerData.HasKey("display_name") Then
		    CoreName = registerData.Value("display_name")
		  End If
		  
		  IsReady = True
		  
		  ' Subscribe to zones and outputs to get initial data and changes
		  SubscribeZones()
		  SubscribeOutputs()
		  SubscribeSeek()
		  
		  RaiseEvent Connected
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleSocketConnected(sender As RoonWebSocket)
		  System.DebugLog("RoonAPI: WebSocket connected, sending registration...")
		  
		  ' Prepare app info for registration with required and provided services
		  Dim appInfo As Dictionary = Self.AppInfo.Clone
		  
		  ' Add required services
		  Dim requiredServices() As String
		  requiredServices.Append(RoonAPIModule.kServiceTransport)
		  requiredServices.Append(RoonAPIModule.kServiceBrowse)
		  appInfo.Value("required_services") = requiredServices
		  
		  ' Add provided services (empty for now)
		  Dim providedServices() As String
		  appInfo.Value("provided_services") = providedServices
		  
		  ' Add token if we have one
		  If Token <> "" Then
		    appInfo.Value("token") = Token
		    System.DebugLog("RoonAPI: Using existing token")
		  Else
		    System.DebugLog("RoonAPI: No token, requesting new authorization")
		  End If
		  
		  ' Create parameters with appinfo as a nested object
		  Dim params As New Dictionary
		  params.Value("appinfo") = appInfo
		  
		  ' Send registration request using the MOO/1 protocol
		  Socket.SendMooRequest(RoonAPIModule.kServiceRegistry + "/register", appInfo)
		  System.DebugLog("RoonAPI: MOO/1 registration request sent")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleSocketDisconnected(sender As RoonWebSocket)
		  IsReady = False
		  RaiseEvent Disconnected
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleSocketError(sender As RoonWebSocket, errorMessage As String)
		  RaiseEvent Error("Socket error: " + errorMessage)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleZonesChanged(message As Dictionary)
		  ' Handle both "zones" (initial subscription) and "zones_changed" (updates)
		  Dim zonesKey As String = ""
		  If message.HasKey("zones") Then
		    zonesKey = "zones"
		  ElseIf message.HasKey("zones_changed") Then
		    zonesKey = "zones_changed"
		  End If
		  
		  If zonesKey <> "" Then
		    System.DebugLog("RoonAPI: Processing " + zonesKey + " data - calling HandleZonesChanged")
		    Dim zonesArray As Variant = message.Value(zonesKey)
		    
		    ' Check if it's already a JSONItem array
		    If zonesArray IsA JSONItem Then
		      Dim jsonArray As JSONItem = zonesArray
		      For i As Integer = 0 To jsonArray.Count - 1
		        Try
		          Dim zoneJson As JSONItem = jsonArray.Child(i)
		          Dim zoneDict As New Dictionary
		          
		          ' Convert JSONItem to Dictionary
		          Dim keys() As String = zoneJson.Names
		          For Each key As String In keys
		            zoneDict.Value(key) = zoneJson.Value(key)
		          Next
		          
		          If zoneDict.HasKey("zone_id") Then
		            Zones.Value(zoneDict.Value("zone_id")) = zoneDict
		            System.DebugLog("RoonAPI: Added zone: " + zoneDict.Value("zone_id").StringValue)
		          End If
		        Catch e As RuntimeException
		          System.DebugLog("RoonAPI: Error processing zone " + Str(i) + ": " + e.Message)
		        End Try
		      Next
		    End If
		  End If
		  
		  If message.HasKey("zones_removed") Then
		    Dim removedArray As Variant = message.Value("zones_removed")
		    Try
		      Dim removedArr() As Variant = removedArray
		      For Each removedItem As Variant In removedArr
		        Dim zoneId As String = removedItem.StringValue
		        If Zones.HasKey(zoneId) Then
		          Zones.Remove(zoneId)
		        End If
		      Next
		    Catch
		      ' Ignore type conversion errors
		    End Try
		  End If
		  
		  System.DebugLog("RoonAPI: About to raise ZonesChanged event")
		  RaiseEvent ZonesChanged
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleZonesSeekChanged(message As Dictionary)
		  If message.HasKey("zones_seek_changed") Then
		    System.DebugLog("RoonAPI: Processing zones_seek_changed data")
		    Dim seekData As Variant = message.Value("zones_seek_changed")
		    
		    ' Check if it's already a JSONItem array
		    If seekData IsA JSONItem Then
		      Dim jsonArray As JSONItem = seekData
		      For i As Integer = 0 To jsonArray.Count - 1
		        Try
		          Dim seekJson As JSONItem = jsonArray.Child(i)
		          Dim seekDict As New Dictionary
		          
		          ' Convert JSONItem to Dictionary
		          Dim keys() As String = seekJson.Names
		          For Each key As String In keys
		            seekDict.Value(key) = seekJson.Value(key)
		          Next
		          
		          If seekDict.HasKey("zone_id") Then
		            Dim zoneId As String = seekDict.Value("zone_id").StringValue
		            
		            ' Update the zone data with seek information
		            If Zones.HasKey(zoneId) Then
		              Dim zoneVariant As Variant = Zones.Value(zoneId)
		              If zoneVariant IsA Dictionary Then
		                Dim zone As Dictionary = zoneVariant
		                
		                ' Update seek_position and length in the zone
		                If seekDict.HasKey("seek_position") Then
		                  zone.Value("seek_position") = seekDict.Value("seek_position")
		                  System.DebugLog("RoonAPI: Updated zone " + zoneId + " seek_position to " + seekDict.Value("seek_position").StringValue)
		                End If
		                If seekDict.HasKey("length") Then
		                  zone.Value("length") = seekDict.Value("length")
		                  System.DebugLog("RoonAPI: Updated zone " + zoneId + " length to " + seekDict.Value("length").StringValue)
		                End If
		                
		                ' Store back the updated zone
		                Zones.Value(zoneId) = zone
		              End If
		            End If
		            
		            RaiseEvent SeekPositionChanged(zoneId, seekDict)
		          End If
		        Catch e As RuntimeException
		          System.DebugLog("RoonAPI: Error processing seek " + Str(i) + ": " + e.Message)
		        End Try
		      Next
		    End If
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub NextTrack(zoneId As String)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim controlData As New Dictionary
		  controlData.Value("zone_or_output_id") = zoneId
		  controlData.Value("control") = "next"
		  
		  System.DebugLog("RoonAPI: Sending next command for zone: " + zoneId)
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/control", controlData)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub Pause(zoneId As String)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim controlData As New Dictionary
		  controlData.Value("zone_or_output_id") = zoneId
		  controlData.Value("control") = "pause"
		  
		  System.DebugLog("RoonAPI: Sending pause command for zone: " + zoneId)
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/control", controlData)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub Play(zoneId As String)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim controlData As New Dictionary
		  controlData.Value("zone_or_output_id") = zoneId
		  controlData.Value("control") = "play"
		  
		  System.DebugLog("RoonAPI: Sending play command for zone: " + zoneId)
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/control", controlData)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub PlayPause(zoneId As String)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim msg As New Dictionary
		  msg.Value("command") = "control"
		  msg.Value("service") = RoonAPIModule.kServiceTransport
		  msg.Value("zone_id") = zoneId
		  msg.Value("control") = "playpause"
		  
		  Socket.SendMessage(msg)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub PreviousTrack(zoneId As String)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim controlData As New Dictionary
		  controlData.Value("zone_or_output_id") = zoneId
		  controlData.Value("control") = "previous"
		  
		  System.DebugLog("RoonAPI: Sending previous command for zone: " + zoneId)
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/control", controlData)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub Seek(zoneId As String, position As Integer)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim seekData As New Dictionary
		  seekData.Value("zone_or_output_id") = zoneId
		  seekData.Value("how") = "absolute"
		  seekData.Value("seconds") = position
		  
		  System.DebugLog("RoonAPI: Seeking to " + Str(position) + " seconds in zone: " + zoneId)
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/seek", seekData)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SetMute(outputId As String, muted As Boolean)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim muteData As New Dictionary
		  muteData.Value("output_id") = outputId
		  If muted Then
		    muteData.Value("how") = "mute"
		  Else
		    muteData.Value("how") = "unmute"
		  End If
		  
		  System.DebugLog("RoonAPI: Setting mute to " + Str(muted) + " for output: " + outputId)
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/change_volume", muteData)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SetVolume(outputId As String, volume As Integer)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim volumeData As New Dictionary
		  volumeData.Value("output_id") = outputId
		  volumeData.Value("how") = "absolute"
		  volumeData.Value("value") = volume
		  
		  System.DebugLog("RoonAPI: Setting volume to " + Str(volume) + " for output: " + outputId)
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/change_volume", volumeData)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub Stop(zoneId As String)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim controlData As New Dictionary
		  controlData.Value("zone_or_output_id") = zoneId
		  controlData.Value("control") = "stop"
		  
		  System.DebugLog("RoonAPI: Sending stop command for zone: " + zoneId)
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/control", controlData)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SubscribeOutputs()
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  ' Utiliser SendMooRequest directement avec subscription_key
		  Dim subscribeData As New Dictionary
		  subscribeData.Value("subscription_key") = "outputs"
		  
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/subscribe_outputs", subscribeData)
		  System.DebugLog("RoonAPI: Subscribing to outputs with MOO/1")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SubscribeSeek()
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  ' S'abonner aux changements de position de lecture
		  Dim subscribeData As New Dictionary
		  subscribeData.Value("subscription_key") = "zones_seek_changed"
		  
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/subscribe_zones_seek_changed", subscribeData)
		  System.DebugLog("RoonAPI: Subscribing to zones seek changes with MOO/1")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SubscribeZones()
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  ' Utiliser SendMooRequest directement avec subscription_key
		  Dim subscribeData As New Dictionary
		  subscribeData.Value("subscription_key") = "zones"
		  
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/subscribe_zones", subscribeData)
		  System.DebugLog("RoonAPI: Subscribing to zones with MOO/1")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub UpdateCurrentVolumeFromOutput(outputId As String)
		  CurrentOutputId = outputId
		  
		  If Outputs.HasKey(outputId) Then
		    Try
		      Dim output As Variant = Outputs.Value(outputId)
		      If output IsA Dictionary Then
		        Dim outputDict As Dictionary = output
		        If outputDict.HasKey("volume") Then
		          Dim volumeVariant As Variant = outputDict.Value("volume")
		          
		          ' Handle JSONItem or Dictionary volume data
		          If volumeVariant IsA JSONItem Then
		            Dim volumeJson As JSONItem = volumeVariant
		            If volumeJson.HasName("value") Then
		              CurrentVolume = volumeJson.Value("value")
		            End If
		            If volumeJson.HasName("is_muted") Then
		              CurrentIsMuted = volumeJson.Value("is_muted")
		            End If
		          ElseIf volumeVariant IsA Dictionary Then
		            Dim volumeDict As Dictionary = volumeVariant
		            If volumeDict.HasKey("value") Then
		              CurrentVolume = volumeDict.Value("value")
		            End If
		            If volumeDict.HasKey("is_muted") Then
		              CurrentIsMuted = volumeDict.Value("is_muted")
		            End If
		          End If
		          
		          System.DebugLog("RoonAPI: Updated CurrentVolume to " + Str(CurrentVolume) + ", muted: " + Str(CurrentIsMuted))
		        End If
		      End If
		    Catch e As RuntimeException
		      System.DebugLog("RoonAPI: Error updating current volume: " + e.Message)
		    End Try
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub VolumeDown(outputId As String)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim volumeData As New Dictionary
		  volumeData.Value("output_id") = outputId
		  volumeData.Value("how") = "relative"
		  volumeData.Value("value") = -1
		  
		  System.DebugLog("RoonAPI: Volume down for output: " + outputId)
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/change_volume", volumeData)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub VolumeUp(outputId As String)
		  If Socket = Nil Or Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim volumeData As New Dictionary
		  volumeData.Value("output_id") = outputId
		  volumeData.Value("how") = "relative"
		  volumeData.Value("value") = 1
		  
		  System.DebugLog("RoonAPI: Volume up for output: " + outputId)
		  Socket.SendMooRequest(RoonAPIModule.kServiceTransport + "/change_volume", volumeData)
		End Sub
	#tag EndMethod


	#tag Hook, Flags = &h0
		Event Connected()
	#tag EndHook

	#tag Hook, Flags = &h0
		Event Disconnected()
	#tag EndHook

	#tag Hook, Flags = &h0
		Event Error(message As String)
	#tag EndHook

	#tag Hook, Flags = &h0
		Event OutputsChanged()
	#tag EndHook

	#tag Hook, Flags = &h0
		Event SeekPositionChanged(zoneId As String, seekData As Dictionary)
	#tag EndHook

	#tag Hook, Flags = &h0
		Event ZonesChanged()
	#tag EndHook


	#tag Note, Name = RoonAPI Quick Reference
		# RoonAPI for Xojo - Quick Reference Guide
		
		## Overview
		RoonAPI is a high-level Xojo wrapper for the Roon Audio API that provides simple access to Roon music servers on your network. It handles discovery, authentication, zone management, transport controls, and volume management.
		
		## Key Features
		- **Automatic Discovery**: Find Roon servers on your network using SOOD protocol
		- **Simple Authentication**: Token-based authentication with automatic persistence
		- **High-Level Properties**: Access current volume, zones, and playback state via simple properties
		- **Transport Controls**: Play, pause, next, previous, stop, seek
		- **Volume Management**: Get/set volume, mute/unmute
		- **Real-time Updates**: Automatic updates via WebSocket subscriptions
		- **Album Art**: Direct HTTP URLs for cover art
		
		## Quick Start Example
		
		```xojo
		' 1. Create app info
		Dim appInfo As New Dictionary
		appInfo.Value("extension_id") = "org.example.roon-xojo"
		appInfo.Value("display_name") = "Roon Xojo Example"
		appInfo.Value("display_version") = "1.0.0"
		appInfo.Value("publisher") = "Example Publisher"
		appInfo.Value("email") = "roon@example.org"
		
		' 2. Create RoonAPI instance
		Dim roonAPI As New RoonAPI(appInfo, "", "192.0.2.10")
		
		' 3. Connect event handlers
		AddHandler roonAPI.Connected, AddressOf HandleConnected
		AddHandler roonAPI.ZonesChanged, AddressOf HandleZonesChanged
		
		' 4. Connect to server
		roonAPI.Connect()
		```
		
		## High-Level Properties (Auto-Updated)
		
		### Volume & Output
		- **CurrentVolume As Integer** - Current volume (0-100)
		- **CurrentIsMuted As Boolean** - Mute state
		- **CurrentOutputId As String** - Active output ID
		
		### Connection & State
		- **IsReady As Boolean** - True when connected and authenticated
		- **Host As String** - Server IP address
		- **CoreName As String** - Roon server name
		- **Token As String** - Authentication token (save this!)
		
		### Data Collections
		- **Zones As Dictionary** - All available zones (zone_id -> zone data)
		- **Outputs As Dictionary** - All available outputs (output_id -> output data)
		
		## Transport Control Examples
		
		```xojo
		' Get first zone ID
		Dim zoneId As String = ""
		For Each key As Variant In roonAPI.Zones.Keys
		    zoneId = key.StringValue
		    Exit For key
		Next
		
		' Basic transport controls
		roonAPI.Play(zoneId)
		roonAPI.Pause(zoneId)
		roonAPI.NextTrack(zoneId)
		roonAPI.PreviousTrack(zoneId)
		roonAPI.Stop(zoneId)
		
		' Seek to 2 minutes (120 seconds)
		roonAPI.Seek(zoneId, 120)
		```
		
		## Volume Control Examples
		
		```xojo
		' Get output ID from zone
		Dim outputId As String = roonAPI.CurrentOutputId
		
		' Direct volume control
		roonAPI.SetVolume(outputId, 75)  ' Set to 75%
		roonAPI.VolumeUp(outputId)       ' +1
		roonAPI.VolumeDown(outputId)     ' -1
		roonAPI.SetMute(outputId, True)  ' Mute
		
		' Read current state
		Dim currentVol As Integer = roonAPI.CurrentVolume
		Dim isMuted As Boolean = roonAPI.CurrentIsMuted
		```
		
		## Zone Management Examples
		
		```xojo
		' List all zones
		For Each zoneId As Variant In roonAPI.Zones.Keys
		    Dim zone As Dictionary = roonAPI.Zones.Value(zoneId)
		    Dim name As String = zone.Lookup("display_name", "Unknown")
		    Dim state As String = zone.Lookup("state", "stopped")
		    System.DebugLog("Zone: " + name + " (" + state + ")")
		Next
		
		' Find zone by name
		Dim kitchenZone As Dictionary = roonAPI.GetZoneByName("Kitchen")
		If kitchenZone <> Nil Then
		    Dim zoneId As String = kitchenZone.Value("zone_id")
		    roonAPI.Play(zoneId)
		End If
		```
		
		## Event Handling
		
		```xojo
		' Connection events
		Sub HandleConnected(sender As RoonAPI)
		    System.DebugLog("Connected to: " + sender.CoreName)
		    ' Save token for future connections
		    SaveToken(sender.Token)
		End Sub
		
		' Zone changes (new zones, zone state changes)
		Sub HandleZonesChanged(sender As RoonAPI)
		    ' Update your zone list UI
		    UpdateZoneSelector()
		End Sub
		
		' Output changes (volume, mute state changes)
		Sub HandleOutputsChanged(sender As RoonAPI)
		    ' Update volume controls - or just read the properties!
		    VolumeSlider.Value = sender.CurrentVolume
		    MuteButton.Pressed = sender.CurrentIsMuted
		End Sub
		```
		
		## Album Art
		
		```xojo
		' Get current playing track info
		Dim zone As Dictionary = roonAPI.Zones.Value(currentZoneId)
		If zone.HasKey("now_playing") Then
		    Dim nowPlaying As Dictionary = zone.Value("now_playing")
		    If nowPlaying.HasKey("image_key") Then
		        Dim imageKey As String = nowPlaying.Value("image_key")
		        
		        ' Get HTTP URL for album art
		        Dim imageURL As String = roonAPI.GetImageURL(imageKey, 300, 300)
		        
		        ' Download and display (you handle the HTTP request)
		        ' Example: LoadImageFromURL(imageURL)
		    End If
		End If
		```
		
		## Discovery Example
		
		```xojo
		' Auto-discover Roon servers
		Dim discovery As New RoonDiscovery
		AddHandler discovery.ServerDiscovered, AddressOf HandleServerFound
		discovery.StartDiscovery()
		
		Sub HandleServerFound(sender As RoonDiscovery, serverInfo As Dictionary)
		    Dim serverIP As String = serverInfo.Value("ip")
		    Dim serverName As String = serverInfo.Value("display_name")
		    System.DebugLog("Found: " + serverName + " at " + serverIP)
		    
		    ' Connect to this server
		    Dim roonAPI As New RoonAPI(appInfo, savedToken, serverIP)
		    roonAPI.Connect()
		End Sub
		```
		
		## Error Handling
		
		```xojo
		AddHandler roonAPI.Error, AddressOf HandleError
		AddHandler roonAPI.Disconnected, AddressOf HandleDisconnected
		
		Sub HandleError(sender As RoonAPI, message As String)
		    System.DebugLog("Roon Error: " + message)
		    ' Handle authentication failures, network issues, etc.
		End Sub
		
		Sub HandleDisconnected(sender As RoonAPI)
		    System.DebugLog("Disconnected from Roon server")
		    ' Update UI to show disconnected state
		End Sub
		```
		
		## Notes
		- **MBS Plugin Required**: Uses MBS Plugin for UDP discovery
		- **Automatic Reconnection**: Not implemented - handle in your app
		- **Thread Safety**: All methods should be called from the main thread
		- **Token Persistence**: Save the Token property after successful connection
		- **Real-time Updates**: Properties like CurrentVolume update automatically
		- **Simple API**: Focus on reading properties rather than parsing dictionaries
		
		## Dependencies
		- MBS Plugin (for UDPSocketMBS in discovery)
		- Modern Xojo (Desktop API, not legacy Window API)
		- Network access to Roon server on port 9330
		
	#tag EndNote


	#tag Property, Flags = &h0
		AppInfo As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h0
		CoreId As String
	#tag EndProperty

	#tag Property, Flags = &h0
		CoreName As String
	#tag EndProperty

	#tag Property, Flags = &h0
		CurrentAlbumArt As Picture
	#tag EndProperty

	#tag Property, Flags = &h0
		CurrentIsMuted As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		CurrentOutputId As String
	#tag EndProperty

	#tag Property, Flags = &h0
		CurrentVolume As Integer
	#tag EndProperty

	#tag Property, Flags = &h0
		Host As String
	#tag EndProperty

	#tag Property, Flags = &h0
		IsExiting As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		IsReady As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		Outputs As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h0
		Port As Integer
	#tag EndProperty

	#tag Property, Flags = &h0
		Socket As RoonWebSocket
	#tag EndProperty

	#tag Property, Flags = &h21
		Private StateCallbacks As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h0
		Token As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private VolumeControls As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h0
		Zones As Dictionary
	#tag EndProperty


	#tag ViewBehavior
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
			Name="Left"
			Visible=true
			Group="Position"
			InitialValue="0"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Top"
			Visible=true
			Group="Position"
			InitialValue="0"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Host"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType="MultiLineEditor"
		#tag EndViewProperty
		#tag ViewProperty
			Name="Token"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType="MultiLineEditor"
		#tag EndViewProperty
		#tag ViewProperty
			Name="CoreId"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType="MultiLineEditor"
		#tag EndViewProperty
		#tag ViewProperty
			Name="CoreName"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType="MultiLineEditor"
		#tag EndViewProperty
		#tag ViewProperty
			Name="IsReady"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Boolean"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="IsExiting"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Boolean"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="Port"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="CurrentAlbumArt"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Picture"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="CurrentVolume"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="CurrentIsMuted"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Boolean"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="CurrentOutputId"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="String"
			EditorType=""
		#tag EndViewProperty
	#tag EndViewBehavior
End Class
#tag EndClass
