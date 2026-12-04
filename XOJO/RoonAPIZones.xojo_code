#tag Module
Protected Module RoonAPIZones
	#tag Method, Flags = &h0
		Sub ConvenienceSwitch(api As RoonAPI, outputId As String, controlKey As String = "")
		  ' Active le commutateur de convenance
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim msg As New Dictionary
		  msg.Value("command") = "convenience_switch"
		  msg.Value("service") = RoonAPIModule.kControlSource  
		  msg.Value("output_id") = outputId
		  If controlKey <> "" Then
		    msg.Value("control_key") = controlKey
		  End If
		  
		  api.Socket.SendMessage(msg)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetGroupedOutputs(api As RoonAPI, outputId As String) As String()
		  ' Récupère tous les IDs des sorties du même groupe
		  Dim result() As String
		  
		  If api.Outputs = Nil Or Not api.Outputs.HasKey(outputId) Then Return result
		  
		  Dim output As Dictionary = api.Outputs.Value(outputId)
		  If output.HasKey("can_group_with_output_ids") Then
		    Dim groupableIds() As Variant = output.Value("can_group_with_output_ids")
		    For Each id As Variant In groupableIds
		      result.Append(id.StringValue)
		    Next
		  End If
		  
		  Return result
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetOutputByName(api As RoonAPI, outputName As String) As Dictionary
		  ' Trouve une sortie par son nom
		  If api.Outputs = Nil Then Return Nil
		  
		  For Each key As Variant In api.Outputs.Keys
		    Dim output As Dictionary = api.Outputs.Value(key)
		    If output.HasKey("display_name") And output.Value("display_name").StringValue = outputName Then
		      Return output
		    End If
		  Next
		  
		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetZoneByName(api As RoonAPI, zoneName As String) As Dictionary
		  ' Trouve une zone par son nom
		  If api.Zones = Nil Then Return Nil
		  
		  For Each key As Variant In api.Zones.Keys
		    Dim zone As Dictionary = api.Zones.Value(key)
		    If zone.HasKey("display_name") And zone.Value("display_name").StringValue = zoneName Then
		      Return zone
		    End If
		  Next
		  
		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetZonesByOutputIds(api As RoonAPI, outputIds() As String) As Dictionary()
		  ' Récupère les zones correspondant aux IDs de sortie donnés
		  Dim result() As Dictionary
		  
		  If api.Zones = Nil Then Return result
		  
		  For Each zoneKey As Variant In api.Zones.Keys
		    Dim zone As Dictionary = api.Zones.Value(zoneKey)
		    If zone.HasKey("outputs") Then
		      Dim outputs() As Variant = zone.Value("outputs")
		      For Each outputVar As Variant In outputs
		        Dim output As Dictionary = outputVar
		        Dim outputId As String = output.Lookup("output_id", "").StringValue
		        For Each searchId As String In outputIds
		          If outputId = searchId Then
		            result.Append(zone)
		            Exit For outputVar
		          End If
		        Next
		      Next
		    End If
		  Next
		  
		  Return result
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub GroupOutputs(api As RoonAPI, outputIds() As String)
		  ' Groupe plusieurs sorties ensemble
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  If outputIds.Count < 2 Then Return
		  
		  Dim msg As New Dictionary
		  msg.Value("command") = "group_outputs"
		  msg.Value("service") = RoonAPIModule.kServiceTransport
		  msg.Value("output_ids") = outputIds
		  
		  api.Socket.SendMessage(msg)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function IsGrouped(api As RoonAPI, outputId As String) As Boolean
		  ' Vérifie si une sortie fait partie d'un groupe
		  If api.Outputs = Nil Or Not api.Outputs.HasKey(outputId) Then Return False
		  
		  Dim output As Dictionary = api.Outputs.Value(outputId)
		  If output.HasKey("can_group_with_output_ids") Then
		    Dim groupableIds() As Variant = output.Value("can_group_with_output_ids")
		    Return groupableIds.Count > 1
		  End If
		  
		  Return False
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub StandbyOutput(api As RoonAPI, outputId As String, controlKey As String = "")
		  ' Met une sortie en veille
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim msg As New Dictionary
		  msg.Value("command") = "standby"
		  msg.Value("service") = RoonAPIModule.kControlSource
		  msg.Value("output_id") = outputId
		  If controlKey <> "" Then
		    msg.Value("control_key") = controlKey
		  End If
		  
		  api.Socket.SendMessage(msg)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub TransferZone(api As RoonAPI, fromZoneId As String, toZoneId As String)
		  ' Transfère la lecture d'une zone vers une autre
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim msg As New Dictionary
		  msg.Value("command") = "transfer_zone"
		  msg.Value("service") = RoonAPIModule.kServiceTransport
		  msg.Value("from_zone_or_output_id") = fromZoneId
		  msg.Value("to_zone_or_output_id") = toZoneId
		  
		  api.Socket.SendMessage(msg)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub UngroupOutputs(api As RoonAPI, outputIds() As String)
		  ' Sépare des sorties groupées
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim msg As New Dictionary
		  msg.Value("command") = "ungroup_outputs"
		  msg.Value("service") = RoonAPIModule.kServiceTransport
		  msg.Value("output_ids") = outputIds
		  
		  api.Socket.SendMessage(msg)
		End Sub
	#tag EndMethod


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
	#tag EndViewBehavior
End Module
#tag EndModule
