#tag Module
Protected Module RoonAPIPlayback
	#tag Method, Flags = &h0
		Sub PlayAlbum(api As RoonAPI, zoneId As String, artistName As String, albumName As String, action As String = "Play Now")
		  ' Joue un album spécifique
		  Dim path() As String
		  path.Append("Library")
		  path.Append("Artists")
		  path.Append(artistName)
		  path.Append(albumName)
		  
		  PlayMedia(api, zoneId, path, action)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub PlayArtist(api As RoonAPI, zoneId As String, artistName As String, action As String = "Start Radio")
		  ' Joue la radio d'un artiste
		  Dim path() As String
		  path.Append("Library")
		  path.Append("Artists")
		  path.Append(artistName)
		  
		  PlayMedia(api, zoneId, path, action)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub PlayGenre(api As RoonAPI, zoneId As String, genreName As String, action As String = "Start Radio")
		  ' Joue un genre musical
		  Dim path() As String
		  path.Append("Library")
		  path.Append("Genres")
		  path.Append(genreName)
		  
		  PlayMedia(api, zoneId, path, action)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub PlayMedia(api As RoonAPI, zoneId As String, mediaPath() As String, action As String = "")
		  ' Joue un média spécifié par son chemin
		  ' mediaPath: ["Library", "Artists", "Neil Young", "Harvest"]
		  ' action: "Play Now", "Queue", "Start Radio", etc.
		  
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  ' D'abord browse pour trouver le média
		  Dim browseOpts As New Dictionary
		  browseOpts.Value("zone_or_output_id") = zoneId
		  browseOpts.Value("hierarchy") = "browse"
		  browseOpts.Value("count") = 100
		  browseOpts.Value("pop_all") = True
		  
		  ' Navigue dans le chemin spécifié
		  For Each pathItem As String In mediaPath
		    browseOpts.Value("item_key") = pathItem
		    ' Dans une vraie implémentation, il faudrait attendre les réponses asynchrones
		    Dim requestId As Integer = api.Socket.SendRequest(RoonAPIModule.kServiceBrowse, "browse", browseOpts)
		  Next
		  
		  ' Puis joue le média trouvé avec l'action spécifiée
		  If action <> "" Then
		    Dim playOpts As New Dictionary
		    playOpts.Value("zone_or_output_id") = zoneId
		    playOpts.Value("action") = action
		    Dim requestId As Integer = api.Socket.SendRequest(RoonAPIModule.kServiceBrowse, "action", playOpts)
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub PlayNow(api As RoonAPI, zoneId As String, mediaPath() As String)
		  ' Joue immédiatement un média
		  PlayMedia(api, zoneId, mediaPath, "Play Now")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub PlayPlaylist(api As RoonAPI, zoneId As String, playlistName As String, action As String = "Play Now")
		  ' Joue une playlist
		  Dim path() As String
		  path.Append("Playlists")
		  path.Append(playlistName)
		  
		  PlayMedia(api, zoneId, path, action)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub PlayRadioStation(api As RoonAPI, zoneId As String, stationName As String)
		  ' Joue une station de radio
		  Dim path() As String
		  path.Append("My Live Radio")
		  path.Append(stationName)
		  
		  PlayMedia(api, zoneId, path, "Play Now")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub QueueMedia(api As RoonAPI, zoneId As String, mediaPath() As String)
		  ' Ajoute un média à la queue
		  PlayMedia(api, zoneId, mediaPath, "Queue")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SetAutoRadio(api As RoonAPI, zoneId As String, enable As Boolean = True)
		  ' Active/désactive la radio automatique
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim msg As New Dictionary
		  msg.Value("command") = "change_settings"
		  msg.Value("service") = RoonAPIModule.kServiceTransport
		  msg.Value("zone_id") = zoneId
		  
		  Dim settings As New Dictionary
		  settings.Value("auto_radio") = enable
		  msg.Value("settings") = settings
		  
		  api.Socket.SendMessage(msg)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SetLoop(api As RoonAPI, zoneId As String, loopMode As String = "loop")
		  ' Change le mode de répétition
		  ' loopMode: "disabled", "loop", "loop_one", "next", "random"
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim msg As New Dictionary
		  msg.Value("command") = "change_settings"
		  msg.Value("service") = RoonAPIModule.kServiceTransport
		  msg.Value("zone_id") = zoneId
		  
		  Dim settings As New Dictionary
		  settings.Value("loop") = loopMode
		  msg.Value("settings") = settings
		  
		  api.Socket.SendMessage(msg)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub Shuffle(api As RoonAPI, zoneId As String, enable As Boolean = True)
		  ' Active/désactive le mode shuffle
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return
		  
		  Dim msg As New Dictionary
		  msg.Value("command") = "change_settings"
		  msg.Value("service") = RoonAPIModule.kServiceTransport
		  msg.Value("zone_id") = zoneId
		  
		  Dim settings As New Dictionary
		  settings.Value("shuffle") = enable
		  msg.Value("settings") = settings
		  
		  api.Socket.SendMessage(msg)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub StartRadio(api As RoonAPI, zoneId As String, mediaPath() As String)
		  ' Démarre une radio basée sur un média
		  PlayMedia(api, zoneId, mediaPath, "Start Radio")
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
