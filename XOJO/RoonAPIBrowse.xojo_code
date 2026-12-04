#tag Module
Protected Module RoonAPIBrowse
	#tag Method, Flags = &h0
		Function Browse(api As RoonAPI, options As Dictionary) As Dictionary
		  ' Méthode browse principale pour naviguer dans la hiérarchie musicale
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return Nil
		  
		  Dim requestId As Integer = api.Socket.SendRequest(RoonAPIModule.kServiceBrowse, "browse", options)
		  
		  ' Attendre la réponse (simplifiée pour l'instant)
		  ' Dans une vraie implémentation, il faudrait un système de callbacks asynchrones
		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function BrowseAlbums(api As RoonAPI, zoneId As String, artistName As String = "") As Dictionary
		  ' Browse les albums (optionnel par artiste)
		  Dim opts As New Dictionary
		  opts.Value("zone_or_output_id") = zoneId
		  opts.Value("hierarchy") = "browse"
		  opts.Value("count") = 100
		  
		  Dim pathItems() As String
		  pathItems.Append("Library")
		  If artistName <> "" Then
		    pathItems.Append("Artists")
		    pathItems.Append(artistName)
		  Else
		    pathItems.Append("Albums")
		  End If
		  opts.Value("item_key") = pathItems
		  
		  Return Browse(api, opts)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function BrowseArtists(api As RoonAPI, zoneId As String) As Dictionary
		  ' Browse les artistes
		  Dim opts As New Dictionary
		  opts.Value("zone_or_output_id") = zoneId
		  opts.Value("hierarchy") = "browse"
		  opts.Value("count") = 100
		  
		  Dim pathItems() As String
		  pathItems.Append("Library")
		  pathItems.Append("Artists")
		  opts.Value("item_key") = pathItems
		  
		  Return Browse(api, opts)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function BrowseLibrary(api As RoonAPI, zoneId As String) As Dictionary
		  ' Browse la bibliothèque musicale
		  Dim opts As New Dictionary
		  opts.Value("zone_or_output_id") = zoneId
		  opts.Value("hierarchy") = "browse"
		  opts.Value("count") = 100
		  opts.Value("pop_all") = True
		  
		  Return Browse(api, opts)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function BrowsePlaylists(api As RoonAPI, zoneId As String) As Dictionary
		  ' Browse les playlists
		  Dim opts As New Dictionary
		  opts.Value("zone_or_output_id") = zoneId
		  opts.Value("hierarchy") = "browse"
		  opts.Value("count") = 100
		  
		  Dim pathItems() As String
		  pathItems.Append("Playlists")
		  opts.Value("item_key") = pathItems
		  
		  Return Browse(api, opts)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function BrowseRadio(api As RoonAPI, zoneId As String) As Dictionary
		  ' Browse les stations radio
		  Dim opts As New Dictionary
		  opts.Value("zone_or_output_id") = zoneId
		  opts.Value("hierarchy") = "browse"
		  opts.Value("count") = 100
		  
		  Dim pathItems() As String
		  pathItems.Append("My Live Radio")
		  opts.Value("item_key") = pathItems
		  
		  Return Browse(api, opts)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function Load(api As RoonAPI, options As Dictionary) As Dictionary
		  ' Charge une page de contenu browse
		  If api.Socket = Nil Or api.Socket.State <> M_WebSocket.WebSocket_MTC.States.Connected Then Return Nil
		  
		  Dim requestId As Integer = api.Socket.SendRequest(RoonAPIModule.kServiceBrowse, "load", options)
		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function SearchMedia(api As RoonAPI, zoneId As String, query As String, mediaType As String = "") As Dictionary
		  ' Recherche dans la médiathèque
		  Dim opts As New Dictionary
		  opts.Value("zone_or_output_id") = zoneId
		  opts.Value("hierarchy") = "browse"
		  opts.Value("count") = 100
		  opts.Value("input") = query
		  
		  ' Types: "artist", "album", "track", "playlist", "genre", etc.
		  If mediaType <> "" Then
		    opts.Value("search_media_type") = mediaType
		  End If
		  
		  Return Browse(api, opts)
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
