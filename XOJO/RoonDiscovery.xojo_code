#tag Class
Protected Class RoonDiscovery
	#tag Method, Flags = &h0
		Sub Constructor()
		  DiscoveredServers = New Dictionary
		  IsSearching = False
		  SearchTimeout = 5000
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetFirstServer() As Dictionary
		  If DiscoveredServers.KeyCount > 0 Then
		    Return DiscoveredServers.Value(DiscoveredServers.Key(0))
		  End If
		  
		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetServerByName(name As String) As Dictionary
		  For Each key As Variant In DiscoveredServers.Keys
		    Dim server As Dictionary = DiscoveredServers.Value(key)
		    If server.HasKey("display_name") And server.Value("display_name") = name Then
		      Return server
		    ElseIf server.HasKey("core_name") And server.Value("core_name") = name Then
		      Return server
		    End If
		  Next
		  
		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleDataReceived(sender As UDPSocketMBS)
		  Dim datagram As DatagramMBS = sender.Read
		  If datagram <> Nil Then
		    Dim data As MemoryBlock = datagram.Data
		    Dim fromAddress As String = datagram.Address
		    
		    If data.Size >= 4 And data.StringValue(0, 4) = "SOOD" Then
		      ParseSoodResponse(data, fromAddress)
		    End If
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleSocketError(sender As UDPSocketMBS)
		  RaiseEvent Error("Discovery socket error: " + Str(sender.LastError))
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub HandleTimeout(sender As Timer)
		  StopDiscovery()
		  RaiseEvent DiscoveryComplete(DiscoveredServers)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ParseSoodResponse(data As MemoryBlock, fromAddress As String)
		  Dim properties As Dictionary = RoonAPIModule.ParseSoodResponse(data)
		  If properties = Nil Then Return
		  
		  Dim serverInfo As New Dictionary
		  serverInfo.Value("ip") = fromAddress
		  
		  ' Copy all properties from SOOD response
		  For Each key As Variant In properties.Keys
		    serverInfo.Value(key) = properties.Value(key)
		  Next
		  
		  ' Check if this is a Roon server by looking for the service_id
		  If serverInfo.HasKey("service_id") Then
		    Dim serviceId As String = serverInfo.Value("service_id").StringValue
		    If serviceId = RoonAPIModule.kSoodServiceId Then
		      If serverInfo.HasKey("unique_id") Then
		        Dim uniqueId As String = serverInfo.Value("unique_id")
		        If Not DiscoveredServers.HasKey(uniqueId) Then
		          DiscoveredServers.Value(uniqueId) = serverInfo
		          RaiseEvent ServerDiscovered(serverInfo)
		        End If
		      End If
		    End If
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub SendDiscoveryQuery()
		  If UDPSocket = Nil Then Return
		  
		  Dim queryData As MemoryBlock = RoonAPIModule.CreateSoodQuery()
		  Dim port As Integer = Val(Str(RoonAPIModule.kSoodPort))
		  Dim res As Integer
		  
		  ' Send broadcast
		  res = UDPSocket.SendMessage(queryData, "255.255.255.255", port)
		  
		  ' Send multicast to official Roon multicast address
		  res = UDPSocket.SendMessage(queryData, RoonAPIModule.kSoodMulticastIP, port)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub StartDiscovery()
		  If IsSearching Then Return
		  
		  IsSearching = True
		  DiscoveredServers = New Dictionary
		  
		  UDPSocket = New UDPSocketMBS
		  AddHandler UDPSocket.DataAvailable, AddressOf HandleDataReceived
		  AddHandler UDPSocket.Error, AddressOf HandleSocketError
		  
		  ' Bind to any available port for listening
		  UDPSocket.Bind(0)
		  
		  ' Enable broadcast and multicast
		  UDPSocket.Broadcast = True
		  UDPSocket.MulticastLoop = True
		  
		  ' Send discovery queries
		  SendDiscoveryQuery()
		  
		  ' Start timeout timer
		  TimeoutTimer = New Timer
		  AddHandler TimeoutTimer.Action, AddressOf HandleTimeout
		  TimeoutTimer.Period = SearchTimeout
		  TimeoutTimer.RunMode = Timer.RunModes.Single
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub StopDiscovery()
		  IsSearching = False
		  
		  If TimeoutTimer <> Nil Then
		    TimeoutTimer.RunMode = Timer.RunModes.Off
		    TimeoutTimer = Nil
		  End If
		  
		  If UDPSocket <> Nil Then
		    UDPSocket = Nil
		  End If
		End Sub
	#tag EndMethod


	#tag Hook, Flags = &h0
		Event DiscoveryComplete(servers As Dictionary)
	#tag EndHook

	#tag Hook, Flags = &h0
		Event Error(message As String)
	#tag EndHook

	#tag Hook, Flags = &h0
		Event ServerDiscovered(serverInfo As Dictionary)
	#tag EndHook


	#tag Property, Flags = &h0
		DiscoveredServers As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h0
		IsSearching As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		SearchTimeout As Integer = 5000
	#tag EndProperty

	#tag Property, Flags = &h21
		Private TimeoutTimer As Timer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private UDPSocket As UDPSocketMBS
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
			Name="IsSearching"
			Visible=false
			Group="Behavior"
			InitialValue=""
			Type="Boolean"
			EditorType=""
		#tag EndViewProperty
		#tag ViewProperty
			Name="SearchTimeout"
			Visible=false
			Group="Behavior"
			InitialValue="5000"
			Type="Integer"
			EditorType=""
		#tag EndViewProperty
	#tag EndViewBehavior
End Class
#tag EndClass
