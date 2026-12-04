#tag Module
Protected Module RoonAPIModule
	#tag Method, Flags = &h0
		Function CreateSoodQuery() As MemoryBlock
		  Dim mb As New MemoryBlock(0)
		  
		  ' SOOD header: "SOOD" + 0x02 + "Q"
		  mb = mb + "SOOD"
		  mb = mb + Chr(2)
		  mb = mb + "Q"
		  
		  ' Add query_service_id property (1 byte length + key + 2 bytes length + value)
		  Dim key As String = "query_service_id"
		  Dim value As String = kSoodServiceId
		  
		  mb = mb + Chr(key.LenB)
		  mb = mb + key
		  
		  Dim valueLen As UInt16 = value.LenB
		  mb = mb + Chr((valueLen And &hFF00) / 256) + Chr(valueLen And &hFF)
		  mb = mb + value
		  
		  ' Add _tid property
		  key = "_tid"
		  value = kSoodTid
		  
		  mb = mb + Chr(key.LenB)
		  mb = mb + key
		  
		  valueLen = value.LenB
		  mb = mb + Chr((valueLen And &hFF00) / 256) + Chr(valueLen And &hFF)
		  mb = mb + value
		  
		  Return mb
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function ParseSoodResponse(data As MemoryBlock) As Dictionary
		  If data.Size < 6 Then Return Nil
		  
		  ' Check SOOD header
		  If data.StringValue(0, 4) <> "SOOD" Then Return Nil
		  If data.Byte(4) <> 2 Then Return Nil
		  If data.StringValue(5, 1) <> "R" Then Return Nil
		  
		  Dim pos As Integer = 6
		  Dim properties As New Dictionary
		  
		  While pos < data.Size
		    ' Read key length (1 byte)
		    If pos >= data.Size Then Exit While
		    Dim keyLen As Integer = data.Byte(pos)
		    pos = pos + 1
		    
		    ' Read key
		    If pos + keyLen > data.Size Then Exit While
		    Dim key As String = data.StringValue(pos, keyLen)
		    pos = pos + keyLen
		    
		    ' Read value length (2 bytes, big endian)
		    If pos + 2 > data.Size Then Exit While
		    Dim valueLen As Integer = data.Byte(pos) * 256 + data.Byte(pos + 1)
		    pos = pos + 2
		    
		    ' Read value
		    If pos + valueLen > data.Size Then Exit While
		    Dim value As String = data.StringValue(pos, valueLen)
		    pos = pos + valueLen
		    
		    properties.Value(key) = value
		  Wend
		  
		  Return properties
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function RoonVersion() As String
		  Return "1.0.0"
		End Function
	#tag EndMethod


	#tag Constant, Name = kControlMute, Type = String, Dynamic = False, Default = \"mute", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kControlSource, Type = String, Dynamic = False, Default = \"com.roonlabs.sourcecontrol:1", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kControlVolume, Type = String, Dynamic = False, Default = \"com.roonlabs.volumecontrol:1", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kPageSize, Type = Double, Dynamic = False, Default = \"100", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kServiceBrowse, Type = String, Dynamic = False, Default = \"com.roonlabs.browse:1", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kServiceImage, Type = String, Dynamic = False, Default = \"com.roonlabs.image:1", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kServicePing, Type = String, Dynamic = False, Default = \"com.roonlabs.ping:1", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kServiceRegistry, Type = String, Dynamic = False, Default = \"com.roonlabs.registry:1", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kServiceSettings, Type = String, Dynamic = False, Default = \"com.roonlabs.settings:1", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kServiceTransport, Type = String, Dynamic = False, Default = \"com.roonlabs.transport:2", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kSoodMulticastIP, Type = String, Dynamic = False, Default = \"239.255.90.90", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kSoodPort, Type = Double, Dynamic = False, Default = \"9003", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kSoodQueryType, Type = String, Dynamic = False, Default = \"SOOD", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kSoodServiceId, Type = String, Dynamic = False, Default = \"00720724-5143-4a9b-abac-0e50cba674bb", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kSoodTid, Type = String, Dynamic = False, Default = \"c64e3888-f2f2-4c4a-9f89-2093ae4217a6", Scope = Public
	#tag EndConstant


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
