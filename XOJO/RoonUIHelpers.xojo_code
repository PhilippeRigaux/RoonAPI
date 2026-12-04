#tag Module
Protected Module RoonUIHelpers
	#tag Property, Flags = &h0
		CurrentGlobalAlbumArt As Picture
	#tag EndProperty
	#tag Method, Flags = &h0
		Function FormatTime(seconds As Integer) As String
		  ' Formate le temps en MM:SS ou HH:MM:SS
		  Dim hours As Integer = seconds / 3600
		  Dim mins As Integer = (seconds Mod 3600) / 60
		  Dim secs As Integer = seconds Mod 60
		  
		  If hours > 0 Then
		    Return Str(hours) + ":" + Format(mins, "00") + ":" + Format(secs, "00")
		  Else
		    Return Str(mins) + ":" + Format(secs, "00")
		  End If
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function FormatTransportState(state As String) As String
		  ' Formate l'état de transport avec des icônes
		  Select Case state.Lowercase
		  Case "playing"
		    Return "▶ Playing"
		  Case "paused"
		    Return "⏸ Paused"
		  Case "stopped"
		    Return "⏹ Stopped"
		  Case "loading"
		    Return "⏳ Loading"
		  Else
		    Return state.Titlecase
		  End Select
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function FormatZoneInfo(zone As Dictionary, zoneId As String) As String
		  ' Formate les informations de zone pour l'affichage
		  Dim info As String
		  
		  ' Zone information
		  info = "━━━━━━━━━━ ZONE INFORMATION ━━━━━━━━━━" + Chr(10)
		  info = info + "Zone: " + zone.Lookup("display_name", "Unknown").StringValue + Chr(10)
		  info = info + "State: " + zone.Lookup("state", "stopped").StringValue.Uppercase + Chr(10)
		  info = info + "Zone ID: " + zoneId + Chr(10)
		  
		  ' Queue information
		  If zone.HasKey("queue_items_remaining") Then
		    Dim queueItems As Integer = zone.Value("queue_items_remaining")
		    info = info + "Queue: " + Str(queueItems) + " items"
		    If zone.HasKey("queue_time_remaining") Then
		      Dim queueTime As Integer = zone.Value("queue_time_remaining")
		      info = info + " (" + FormatTime(queueTime) + " remaining)"
		    End If
		    info = info + Chr(10)
		  End If
		  
		  ' Playback settings
		  If zone.HasKey("settings") Then
		    Dim settings As Dictionary = zone.Value("settings")
		    info = info + Chr(10) + "━━━━━━━━━━ PLAYBACK SETTINGS ━━━━━━━━━━" + Chr(10)
		    info = info + "Loop: " + settings.Lookup("loop", "disabled").StringValue + Chr(10)
		    
		    Dim shuffle As Boolean = settings.Lookup("shuffle", False)
		    info = info + "Shuffle: " + If(shuffle, "On", "Off") + Chr(10)
		    
		    Dim autoRadio As Boolean = settings.Lookup("auto_radio", False)
		    info = info + "Auto Radio: " + If(autoRadio, "On", "Off") + Chr(10)
		  End If
		  
		  ' Now Playing information
		  If zone.HasKey("now_playing") Then
		    Dim nowPlaying As Dictionary = zone.Value("now_playing")
		    info = info + Chr(10) + "━━━━━━━━━━ NOW PLAYING ━━━━━━━━━━" + Chr(10)
		    
		    If nowPlaying.HasKey("three_line") Then
		      Dim threeLine As Dictionary = nowPlaying.Value("three_line")
		      info = info + "Track: " + threeLine.Lookup("line1", "").StringValue + Chr(10)
		      info = info + "Artist: " + threeLine.Lookup("line2", "").StringValue + Chr(10)
		      info = info + "Album: " + threeLine.Lookup("line3", "").StringValue + Chr(10)
		    End If
		    
		    ' Progress information
		    If nowPlaying.HasKey("seek_position") And nowPlaying.HasKey("length") Then
		      Dim seekPos As Integer = nowPlaying.Value("seek_position")
		      Dim length As Integer = nowPlaying.Value("length")
		      If length > 0 Then
		        info = info + "Progress: " + FormatTime(seekPos) + " / " + FormatTime(length) + Chr(10)
		        Dim percent As Double = (seekPos * 100.0) / length
		        info = info + "Position: " + Format(percent, "0.0") + "%" + Chr(10)
		      End If
		    End If
		    
		    ' Additional track info
		    If nowPlaying.HasKey("one_line") Then
		      Dim oneLine As Dictionary = nowPlaying.Value("one_line")
		      info = info + "Summary: " + oneLine.Lookup("line1", "").StringValue + Chr(10)
		    End If
		  End If
		  
		  ' Output information
		  If zone.HasKey("outputs") Then
		    Dim outputs() As Variant = zone.Value("outputs")
		    info = info + Chr(10) + "━━━━━━━━━━ OUTPUTS (" + Str(outputs.Count) + ") ━━━━━━━━━━" + Chr(10)
		    For Each outputVar As Variant In outputs
		      Dim output As Dictionary = outputVar
		      info = info + "• " + output.Lookup("display_name", "Unknown").StringValue
		      
		      ' Volume information
		      If output.HasKey("volume") Then
		        Dim volume As Dictionary = output.Value("volume")
		        Dim vol As Integer = volume.Lookup("value", 0)
		        Dim maxVol As Integer = volume.Lookup("max", 100)
		        info = info + " - Volume: " + Str(vol) + "/" + Str(maxVol)
		        
		        Dim isMuted As Boolean = volume.Lookup("is_muted", False)
		        If isMuted Then
		          info = info + " (MUTED)"
		        End If
		      End If
		      
		      ' Source control information
		      If output.HasKey("source_controls") Then
		        Dim sourceControls() As Variant = output.Value("source_controls")
		        If sourceControls.Count > 0 Then
		          Dim sourceControl As Dictionary = sourceControls(0)
		          info = info + Chr(10) + "  Source: " + sourceControl.Lookup("display_name", "Unknown").StringValue
		          info = info + " (" + sourceControl.Lookup("status", "unknown").StringValue + ")"
		        End If
		      End If
		      
		      info = info + Chr(10)
		    Next
		  End If
		  
		  ' Transport control capabilities
		  info = info + Chr(10) + "━━━━━━━━━━ TRANSPORT CONTROLS ━━━━━━━━━━" + Chr(10)
		  info = info + "Play: " + If(zone.Lookup("is_play_allowed", False), "✓", "✗") + "  "
		  info = info + "Pause: " + If(zone.Lookup("is_pause_allowed", False), "✓", "✗") + "  "
		  info = info + "Next: " + If(zone.Lookup("is_next_allowed", False), "✓", "✗") + "  "
		  info = info + "Previous: " + If(zone.Lookup("is_previous_allowed", False), "✓", "✗") + "  "
		  info = info + "Seek: " + If(zone.Lookup("is_seek_allowed", False), "✓", "✗") + Chr(10)
		  
		  Return info
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetOutputIdForZone(zone As Dictionary) As String
		  ' Récupère l'ID de la première sortie de la zone
		  If zone.HasKey("outputs") Then
		    Dim outputs() As Variant = zone.Value("outputs")
		    If outputs.Count > 0 Then
		      Dim output As Dictionary = outputs(0)
		      Return output.Lookup("output_id", "").StringValue
		    End If
		  End If
		  Return ""
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GetVolumeForZone(zone As Dictionary) As Dictionary
		  ' Récupère les informations de volume pour la première sortie de la zone
		  If zone.HasKey("outputs") Then
		    Dim outputs() As Variant = zone.Value("outputs")
		    If outputs.Count > 0 Then
		      Dim output As Dictionary = outputs(0)
		      If output.HasKey("volume") Then
		        Return output.Value("volume")
		      End If
		    End If
		  End If
		  Return Nil
		End Function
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
